import Foundation
import TsumigeyaCore

/// 管理官方 Ren'Py Web（WebAssembly）运行时（按需下载到 `<dataDir>/runtimes/renpy-web/`），
/// 并在手机本地将桌面原包的 `game/` 目录流式打包为无压缩 `game.zip` 供 WASM 引擎直接启动。
actor RenPyWebRuntimeManager {
    static let shared = RenPyWebRuntimeManager()

    static let runtimeVersion = "8.5.2"
    static let defaultWebZipURL = URL(string: "https://www.renpy.org/dl/8.5.2/renpy-8.5.2-web.zip")!

    private static let maxZipBytes: UInt64 = 3_800_000_000
    private static let copyChunkSize = 256 * 1024

    func runtimeDirectory(dataDir: String) -> URL {
        URL(fileURLWithPath: dataDir, isDirectory: true)
            .appendingPathComponent("runtimes/renpy-web", isDirectory: true)
    }

    func gameZipCacheDirectory(dataDir: String) -> URL {
        URL(fileURLWithPath: dataDir, isDirectory: true)
            .appendingPathComponent("runtimes/renpy-game-zips", isDirectory: true)
    }

    func isInstalled(dataDir: String) -> Bool {
        let dir = runtimeDirectory(dataDir: dataDir)
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.appendingPathComponent("index.html").path) else {
            return false
        }
        let items = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        return items.contains { $0.lowercased().hasSuffix(".wasm") }
    }

    func install(dataDir: String, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        let fm = FileManager.default
        let targetDir = runtimeDirectory(dataDir: dataDir)
        let parentDir = targetDir.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        onProgress(0.03)
        let tempZip = fm.temporaryDirectory.appendingPathComponent("tsmg-renpy-web-\(UUID().uuidString).zip")
        let stagingDir = parentDir.appendingPathComponent("renpy-web-staging-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: tempZip)
            try? fm.removeItem(at: stagingDir)
        }

        try await downloadArchive(from: Self.defaultWebZipURL, to: tempZip) { fraction in
            onProgress(0.05 + fraction * 0.75)
        }

        onProgress(0.84)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        if let err = ZipReader.extract(archive: tempZip.path, to: stagingDir.path, fileManager: fm) {
            throw NSError(domain: "RenPyWeb", code: 2, userInfo: [
                NSLocalizedDescriptionKey: L("解压 Ren'Py Web 运行时失败：%@", err)
            ])
        }

        flattenSingleDirectoryIfNeeded(at: stagingDir, fileManager: fm)

        let entries = (try? fm.contentsOfDirectory(atPath: stagingDir.path)) ?? []
        guard fm.fileExists(atPath: stagingDir.appendingPathComponent("index.html").path),
              entries.contains(where: { $0.lowercased().hasSuffix(".wasm") }) else {
            throw NSError(domain: "RenPyWeb", code: 3, userInfo: [
                NSLocalizedDescriptionKey: L("下载的 Ren'Py Web 运行时缺少必要文件，请稍后重试。")
            ])
        }

        onProgress(0.95)
        if fm.fileExists(atPath: targetDir.path) {
            try fm.removeItem(at: targetDir)
        }
        try fm.moveItem(at: stagingDir, to: targetDir)
        onProgress(1.0)
    }

    func remove(dataDir: String) throws {
        let fm = FileManager.default
        let dir = runtimeDirectory(dataDir: dataDir)
        if fm.fileExists(atPath: dir.path) {
            try fm.removeItem(at: dir)
        }
        let cacheDir = gameZipCacheDirectory(dataDir: dataDir)
        if fm.fileExists(atPath: cacheDir.path) {
            try fm.removeItem(at: cacheDir)
        }
    }

    /// 将桌面原包 Ren'Py 目录中的 `game/` 流式打包为 STORE 模式 `game.zip`，命中签名缓存时直接复用。
    func prepareGameZip(gameID: String, gameDir: URL, dataDir: String) async throws -> URL {
        let cacheDir = gameZipCacheDirectory(dataDir: dataDir)
        return try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let gameSubdir = gameDir.appendingPathComponent("game", isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: gameSubdir.path, isDirectory: &isDir), isDir.boolValue else {
                throw NSError(domain: "RenPyWeb", code: 10, userInfo: [
                    NSLocalizedDescriptionKey: L("未在 Ren'Py 游戏目录中找到 game 文件夹。")
                ])
            }

            try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
            let safeID = gameID.replacingOccurrences(of: #"[^A-Za-z0-9_-]"#, with: "_", options: .regularExpression)
            let zipURL = cacheDir.appendingPathComponent("\(safeID.isEmpty ? "game" : safeID).zip")
            let sigURL = cacheDir.appendingPathComponent("\(safeID.isEmpty ? "game" : safeID).sig")

            let collected = try Self.collectGameFiles(in: gameSubdir, fileManager: fm)
            guard !collected.files.isEmpty else {
                throw NSError(domain: "RenPyWeb", code: 11, userInfo: [
                    NSLocalizedDescriptionKey: L("Ren'Py 的 game 目录为空，无法启动。")
                ])
            }
            guard collected.files.count <= Int(UInt16.max) else {
                throw NSError(domain: "RenPyWeb", code: 13, userInfo: [
                    NSLocalizedDescriptionKey: L("游戏文件数量过多，超出 ZIP 打包限制。")
                ])
            }
            guard collected.totalBytes <= Self.maxZipBytes else {
                throw NSError(domain: "RenPyWeb", code: 12, userInfo: [
                    NSLocalizedDescriptionKey: L("游戏数据体积超过 3.8 GB，超出 iOS Web 运行时限制。")
                ])
            }

            if fm.fileExists(atPath: zipURL.path),
               let cachedSig = try? String(contentsOf: sigURL, encoding: .utf8),
               cachedSig == collected.signature {
                return zipURL
            }

            let tempZip = cacheDir.appendingPathComponent("\(safeID).tmp-\(UUID().uuidString).zip")
            defer { try? fm.removeItem(at: tempZip) }

            try Self.writeStoredZipStreaming(files: collected.files, to: tempZip)
            if fm.fileExists(atPath: zipURL.path) {
                try fm.removeItem(at: zipURL)
            }
            try fm.moveItem(at: tempZip, to: zipURL)
            try? collected.signature.write(to: sigURL, atomically: true, encoding: .utf8)
            return zipURL
        }.value
    }

    // MARK: - 下载辅助

    private func downloadArchive(
        from url: URL,
        to destination: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        var request = URLRequest(url: url, timeoutInterval: 180)
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (asyncBytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw NSError(domain: "RenPyWeb", code: code, userInfo: [
                NSLocalizedDescriptionKey: L("下载 Ren'Py Web 运行时失败（HTTP %lld），请检查网络后重试。", code)
            ])
        }

        let expected = response.expectedContentLength > 0 ? Double(response.expectedContentLength) : 13_000_000.0
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        var buffer = Data()
        buffer.reserveCapacity(Self.copyChunkSize)
        var received: Int64 = 0
        var lastReported = 0.0

        for try await byte in asyncBytes {
            buffer.append(byte)
            received += 1
            if buffer.count >= Self.copyChunkSize {
                try handle.write(contentsOf: buffer)
                buffer.removeAll(keepingCapacity: true)
                let fraction = min(1.0, Double(received) / expected)
                if fraction - lastReported >= 0.02 {
                    lastReported = fraction
                    onProgress(fraction)
                }
            }
        }
        if !buffer.isEmpty {
            try handle.write(contentsOf: buffer)
        }
        onProgress(1.0)
    }

    private func flattenSingleDirectoryIfNeeded(at dir: URL, fileManager: FileManager) {
        guard let children = try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let visible = children.filter { $0.lastPathComponent != "__MACOSX" }
        guard visible.count == 1,
              let only = visible.first,
              (try? only.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            return
        }
        guard let inner = try? fileManager.contentsOfDirectory(at: only, includingPropertiesForKeys: nil) else { return }
        for item in inner {
            let dest = dir.appendingPathComponent(item.lastPathComponent)
            try? fileManager.moveItem(at: item, to: dest)
        }
        try? fileManager.removeItem(at: only)
    }

    // MARK: - 流式 STORE 模式 ZIP 写入

    private struct GameFileEntry {
        let zipPath: String
        let fileURL: URL
        let size: UInt32
        let modified: Date
    }

    private struct CollectedGameFiles {
        let files: [GameFileEntry]
        let totalBytes: UInt64
        let signature: String
    }

    private static let skippedTopDirectories: Set<String> = ["saves", "cache"]

    private static func collectGameFiles(in gameSubdir: URL, fileManager: FileManager) throws -> CollectedGameFiles {
        let resolvedRoot = gameSubdir.standardizedFileURL.resolvingSymlinksInPath()
        let rootPrefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : (resolvedRoot.path + "/")

        guard let enumerator = fileManager.enumerator(
            at: resolvedRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return CollectedGameFiles(files: [], totalBytes: 0, signature: "0:0:0")
        }

        var files: [GameFileEntry] = []
        var totalBytes: UInt64 = 0
        var latestMTime: Int64 = 0

        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard path.hasPrefix(rootPrefix) else { continue }
            let rel = String(path.dropFirst(rootPrefix.count))
            guard !rel.isEmpty else { continue }

            let firstSegment = rel.split(separator: "/", maxSplits: 1).first.map { String($0).lowercased() } ?? ""
            if values?.isDirectory == true {
                if Self.skippedTopDirectories.contains(firstSegment) {
                    enumerator.skipDescendants()
                }
                continue
            }

            guard values?.isRegularFile == true else { continue }
            if Self.skippedTopDirectories.contains(firstSegment) { continue }
            if rel.lowercased().hasSuffix(".bak") { continue }

            let sizeInt = values?.fileSize ?? 0
            guard sizeInt >= 0, sizeInt <= Int(UInt32.max) else { continue }
            let modDate = values?.contentModificationDate ?? Date()
            let mtimeMs = Int64((modDate.timeIntervalSince1970 * 1000.0).rounded())
            if mtimeMs > latestMTime { latestMTime = mtimeMs }

            totalBytes += UInt64(sizeInt)
            files.append(GameFileEntry(
                zipPath: "game/\(rel)",
                fileURL: url,
                size: UInt32(sizeInt),
                modified: modDate))
        }

        files.sort { $0.zipPath < $1.zipPath }
        let sig = "\(files.count):\(totalBytes):\(latestMTime)"
        return CollectedGameFiles(files: files, totalBytes: totalBytes, signature: sig)
    }

    private static func writeStoredZipStreaming(files: [GameFileEntry], to destination: URL) throws {
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let out = try FileHandle(forWritingTo: destination)
        defer { try? out.close() }

        struct CentralRecord {
            let pathBytes: [UInt8]
            let crc: UInt32
            let size: UInt32
            let offset: UInt32
            let dosTime: UInt16
            let dosDate: UInt16
        }

        var central: [CentralRecord] = []
        central.reserveCapacity(files.count)
        var currentOffset: UInt64 = 0

        for item in files {
            let pathBytes = [UInt8](item.zipPath.utf8)
            let (dosTime, dosDate) = dosTimestamp(item.modified)
            let entryOffset = UInt32(currentOffset)

            let crc = try computeFileCRC32(url: item.fileURL)

            var localHeader = Data()
            localHeader.reserveCapacity(30 + pathBytes.count)
            localHeader.append(contentsOf: [0x50, 0x4B, 0x03, 0x04])
            localHeader.append(contentsOf: le16(20))
            localHeader.append(contentsOf: le16(0x0800))
            localHeader.append(contentsOf: le16(0))
            localHeader.append(contentsOf: le16(dosTime))
            localHeader.append(contentsOf: le16(dosDate))
            localHeader.append(contentsOf: le32(crc))
            localHeader.append(contentsOf: le32(item.size))
            localHeader.append(contentsOf: le32(item.size))
            localHeader.append(contentsOf: le16(UInt16(pathBytes.count)))
            localHeader.append(contentsOf: le16(0))
            localHeader.append(contentsOf: pathBytes)

            try out.write(contentsOf: localHeader)
            currentOffset += UInt64(localHeader.count)

            let input = try FileHandle(forReadingFrom: item.fileURL)
            defer { try? input.close() }
            while let chunk = try input.read(upToCount: Self.copyChunkSize), !chunk.isEmpty {
                try out.write(contentsOf: chunk)
                currentOffset += UInt64(chunk.count)
            }

            central.append(CentralRecord(
                pathBytes: pathBytes,
                crc: crc,
                size: item.size,
                offset: entryOffset,
                dosTime: dosTime,
                dosDate: dosDate))
        }

        let centralStart = UInt32(currentOffset)
        var centralData = Data()
        for rec in central {
            centralData.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])
            centralData.append(contentsOf: le16(20))
            centralData.append(contentsOf: le16(20))
            centralData.append(contentsOf: le16(0x0800))
            centralData.append(contentsOf: le16(0))
            centralData.append(contentsOf: le16(rec.dosTime))
            centralData.append(contentsOf: le16(rec.dosDate))
            centralData.append(contentsOf: le32(rec.crc))
            centralData.append(contentsOf: le32(rec.size))
            centralData.append(contentsOf: le32(rec.size))
            centralData.append(contentsOf: le16(UInt16(rec.pathBytes.count)))
            centralData.append(contentsOf: le16(0))
            centralData.append(contentsOf: le16(0))
            centralData.append(contentsOf: le16(0))
            centralData.append(contentsOf: le16(0))
            centralData.append(contentsOf: le32(0))
            centralData.append(contentsOf: le32(rec.offset))
            centralData.append(contentsOf: rec.pathBytes)
        }
        try out.write(contentsOf: centralData)

        let centralSize = UInt32(centralData.count)
        var eocd = Data()
        eocd.append(contentsOf: [0x50, 0x4B, 0x05, 0x06])
        eocd.append(contentsOf: le16(0))
        eocd.append(contentsOf: le16(0))
        eocd.append(contentsOf: le16(UInt16(central.count)))
        eocd.append(contentsOf: le16(UInt16(central.count)))
        eocd.append(contentsOf: le32(centralSize))
        eocd.append(contentsOf: le32(centralStart))
        eocd.append(contentsOf: le16(0))
        try out.write(contentsOf: eocd)
    }

    private static let crc32Table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    private static func computeFileCRC32(url: URL) throws -> UInt32 {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var crc: UInt32 = 0xFFFFFFFF
        while let chunk = try handle.read(upToCount: Self.copyChunkSize), !chunk.isEmpty {
            for byte in chunk {
                let idx = Int((crc ^ UInt32(byte)) & 0xFF)
                crc = crc32Table[idx] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFFFFFF
    }

    private static func le16(_ v: UInt16) -> [UInt8] {
        [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]
    }

    private static func le32(_ v: UInt32) -> [UInt8] {
        [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]
    }

    private static func dosTimestamp(_ date: Date) -> (time: UInt16, date: UInt16) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? .current
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, min(2107, c.year ?? 2026))
        let month = max(1, min(12, c.month ?? 1))
        let day = max(1, min(31, c.day ?? 1))
        let hour = max(0, min(23, c.hour ?? 0))
        let minute = max(0, min(59, c.minute ?? 0))
        let second = max(0, min(59, c.second ?? 0)) / 2
        let dosTime = UInt16((hour << 11) | (minute << 5) | second)
        let dosDate = UInt16(((year - 1980) << 9) | (month << 5) | day)
        return (dosTime, dosDate)
    }
}
