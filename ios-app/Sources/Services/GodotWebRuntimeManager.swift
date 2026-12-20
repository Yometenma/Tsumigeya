import Compression
import Foundation
import TsumigeyaCore

/// Godot 桌面原包 `.pck` 探测结果（支持独立 `.pck` 与嵌入 `.exe` 尾部的 `.pck`）。
struct GodotPackInfo: Sendable, Equatable {
    let fileURL: URL
    let offset: UInt64
    let length: Int
    let formatVersion: UInt32
    let major: UInt32
    let minor: UInt32
    let patch: UInt32

    var runtimeSlot: GodotWebRuntimeSlot {
        major <= 3 ? .godot3 : .godot4
    }

    var versionString: String {
        "\(major).\(minor).\(patch)"
    }
}

enum GodotWebRuntimeSlot: String, CaseIterable, Sendable, Identifiable {
    case godot4
    case godot3

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .godot4: return "Godot 4 (WASM)"
        case .godot3: return "Godot 3 (WASM)"
        }
    }

    var versionTag: String {
        switch self {
        case .godot4: return "4.6.1-stable"
        case .godot3: return "3.5.3-stable"
        }
    }

    var templatesURL: URL {
        URL(string: "https://github.com/godotengine/godot-builds/releases/download/\(versionTag)/Godot_v\(versionTag)_export_templates.tpz")!
    }

    /// 按优先级尝试从 `.tpz` 中提取的 Web 模板条目路径（优先单线程，兼容 iOS WKWebView）。
    var candidateTemplateEntries: [String] {
        switch self {
        case .godot4:
            return ["templates/web_nothreads_release.zip", "templates/web_release.zip"]
        case .godot3:
            return ["templates/webassembly_release.zip"]
        }
    }
}

/// 管理 Godot WebAssembly 运行时模板：
/// 通过 HTTP Range 仅从官方 `.tpz` 中拉取约 10–15MB 的 Web 模板，而非下载整包 ~900MB。
actor GodotWebRuntimeManager {
    static let shared = GodotWebRuntimeManager()

    private static let gdpcMagic: [UInt8] = [0x47, 0x44, 0x50, 0x43] // "GDPC"
    private static let tailProbeBytes: Int64 = 65_536
    private static let copyChunkSize = 256 * 1024

    func runtimeDirectory(slot: GodotWebRuntimeSlot, dataDir: String) -> URL {
        URL(fileURLWithPath: dataDir, isDirectory: true)
            .appendingPathComponent("runtimes/godot-web/\(slot.rawValue)", isDirectory: true)
    }

    func isInstalled(slot: GodotWebRuntimeSlot, dataDir: String) -> Bool {
        let dir = runtimeDirectory(slot: slot, dataDir: dataDir)
        let fm = FileManager.default
        return fm.fileExists(atPath: dir.appendingPathComponent("godot.js").path)
            && fm.fileExists(atPath: dir.appendingPathComponent("godot.wasm").path)
    }

    /// 扫描目录中的独立 `.pck` 或嵌入 `.exe` 尾部的 Godot `.pck`。
    nonisolated static func detectPack(in folderURL: URL) -> GodotPackInfo? {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let sorted = items.sorted { $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased() }

        for url in sorted where url.pathExtension.lowercased() == "pck" {
            if let info = inspectStandalonePack(at: url) {
                return info
            }
        }
        for url in sorted where url.pathExtension.lowercased() == "exe" {
            if let info = inspectEmbeddedPack(at: url) {
                return info
            }
        }
        return nil
    }

    private nonisolated static func inspectStandalonePack(at url: URL) -> GodotPackInfo? {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize), size >= 20,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 20), header.count == 20 else { return nil }
        return parseHeader(header, fileURL: url, offset: 0, length: size)
    }

    private nonisolated static func inspectEmbeddedPack(at url: URL) -> GodotPackInfo? {
        guard let fileSizeInt = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize),
              fileSizeInt >= 32,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        let fileSize = UInt64(fileSizeInt)
        do {
            try handle.seek(toOffset: fileSize - 12)
            guard let trailer = try handle.read(upToCount: 12), trailer.count == 12 else { return nil }
            guard Array(trailer[8..<12]) == gdpcMagic else { return nil }

            let pckSize = readUInt64LE(trailer, at: 0)
            guard pckSize >= 20, pckSize + 12 <= fileSize, pckSize <= UInt64(Int.max) else { return nil }
            let startOffset = fileSize - 12 - pckSize

            try handle.seek(toOffset: startOffset)
            guard let header = try handle.read(upToCount: 20), header.count == 20 else { return nil }
            return parseHeader(header, fileURL: url, offset: startOffset, length: Int(pckSize))
        } catch {
            return nil
        }
    }

    private nonisolated static func parseHeader(_ data: Data, fileURL: URL, offset: UInt64, length: Int) -> GodotPackInfo? {
        guard data.count >= 20, Array(data[0..<4]) == gdpcMagic else { return nil }
        let format = readUInt32LE(data, at: 4)
        let major = readUInt32LE(data, at: 8)
        let minor = readUInt32LE(data, at: 12)
        let patch = readUInt32LE(data, at: 16)
        guard major >= 2, major <= 10 else { return nil }
        return GodotPackInfo(
            fileURL: fileURL,
            offset: offset,
            length: length,
            formatVersion: format,
            major: major,
            minor: minor,
            patch: patch)
    }

    // MARK: - Range 按需下载与安装

    func install(
        slot: GodotWebRuntimeSlot,
        dataDir: String,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let fm = FileManager.default
        let targetDir = runtimeDirectory(slot: slot, dataDir: dataDir)
        let parentDir = targetDir.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        onProgress(0.03)
        let (resolvedURL, totalLength) = try await resolveFinalURLAndLength(slot.templatesURL)
        onProgress(0.08)

        let tailStart = max(0, totalLength - Self.tailProbeBytes)
        let tailData = try await fetchRange(url: resolvedURL, start: tailStart, end: totalLength - 1)
        let eocd = try Self.parseEOCD(tailData)

        let cdOffset = Int64(eocd.cdOffset)
        let cdSize = Int64(eocd.cdSize)
        guard cdOffset >= 0, cdSize > 0, cdOffset + cdSize <= totalLength else {
            throw NSError(domain: "GodotWeb", code: 2, userInfo: [
                NSLocalizedDescriptionKey: L("解析 Godot 模板索引失败，请稍后重试。")
            ])
        }

        let cdData: Data
        if cdOffset >= tailStart && (cdOffset + cdSize) <= totalLength {
            let relStart = Int(cdOffset - tailStart)
            cdData = tailData.subdata(in: relStart..<(relStart + Int(cdSize)))
        } else {
            cdData = try await fetchRange(url: resolvedURL, start: cdOffset, end: cdOffset + cdSize - 1)
        }
        onProgress(0.15)

        let entries = Self.parseCentralDirectory(cdData)
        guard let chosen = slot.candidateTemplateEntries.compactMap({ name in entries[name] }).first else {
            throw NSError(domain: "GodotWeb", code: 3, userInfo: [
                NSLocalizedDescriptionKey: L("未在官方模板中找到 Godot Web 运行时。")
            ])
        }

        // 读取该条目的 Local File Header（30 字节）以确定数据体精确偏移
        let lfhHeader = try await fetchRange(
            url: resolvedURL,
            start: Int64(chosen.localHeaderOffset),
            end: Int64(chosen.localHeaderOffset) + 29)
        guard lfhHeader.count == 30,
              lfhHeader[0] == 0x50, lfhHeader[1] == 0x4B, lfhHeader[2] == 0x03, lfhHeader[3] == 0x04 else {
            throw NSError(domain: "GodotWeb", code: 4, userInfo: [
                NSLocalizedDescriptionKey: L("Godot 模板文件头校验失败。")
            ])
        }
        let lfhNameLen = Int(Self.readUInt16LE(lfhHeader, at: 26))
        let lfhExtraLen = Int(Self.readUInt16LE(lfhHeader, at: 28))
        let payloadStart = Int64(chosen.localHeaderOffset) + 30 + Int64(lfhNameLen) + Int64(lfhExtraLen)
        let payloadEnd = payloadStart + Int64(chosen.compressedSize) - 1

        let rawTemp = fm.temporaryDirectory.appendingPathComponent("tsmg-godot-raw-\(UUID().uuidString).bin")
        let innerZip = fm.temporaryDirectory.appendingPathComponent("tsmg-godot-web-\(UUID().uuidString).zip")
        let stagingDir = parentDir.appendingPathComponent("godot-staging-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: rawTemp)
            try? fm.removeItem(at: innerZip)
            try? fm.removeItem(at: stagingDir)
        }

        try await downloadRangeToFile(
            url: resolvedURL,
            start: payloadStart,
            end: payloadEnd,
            destination: rawTemp
        ) { fraction in
            onProgress(0.18 + fraction * 0.62)
        }

        onProgress(0.82)
        if chosen.compressionMethod == 0 {
            try fm.moveItem(at: rawTemp, to: innerZip)
        } else if chosen.compressionMethod == 8 {
            try Self.inflateRawDeflateFile(from: rawTemp, to: innerZip, expectedSize: Int(chosen.uncompressedSize))
        } else {
            throw NSError(domain: "GodotWeb", code: 5, userInfo: [
                NSLocalizedDescriptionKey: L("不支持的 Godot 模板压缩方式。")
            ])
        }

        onProgress(0.88)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        if let err = ZipReader.extract(archive: innerZip.path, to: stagingDir.path, fileManager: fm) {
            throw NSError(domain: "GodotWeb", code: 6, userInfo: [
                NSLocalizedDescriptionKey: L("解压 Godot Web 模板失败：%@", err)
            ])
        }

        try normalizeTemplateFiles(in: stagingDir, fileManager: fm)
        guard fm.fileExists(atPath: stagingDir.appendingPathComponent("godot.js").path),
              fm.fileExists(atPath: stagingDir.appendingPathComponent("godot.wasm").path) else {
            throw NSError(domain: "GodotWeb", code: 7, userInfo: [
                NSLocalizedDescriptionKey: L("Godot Web 模板缺少必要运行时文件。")
            ])
        }

        onProgress(0.96)
        if fm.fileExists(atPath: targetDir.path) {
            try fm.removeItem(at: targetDir)
        }
        try fm.moveItem(at: stagingDir, to: targetDir)
        onProgress(1.0)
    }

    func remove(slot: GodotWebRuntimeSlot, dataDir: String) throws {
        let dir = runtimeDirectory(slot: slot, dataDir: dataDir)
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }

    /// 统一模板内的 `.js` / `.wasm` 命名，保证根目录始终有 `godot.js` 与 `godot.wasm`。
    private func normalizeTemplateFiles(in dir: URL, fileManager: FileManager) throws {
        let items = (try? fileManager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let targetJS = dir.appendingPathComponent("godot.js")
        let targetWasm = dir.appendingPathComponent("godot.wasm")

        if !fileManager.fileExists(atPath: targetJS.path),
           let js = items.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".js") && !$0.lastPathComponent.lowercased().contains("worker") && !$0.lastPathComponent.lowercased().contains("audio") }) {
            try fileManager.copyItem(at: js, to: targetJS)
        }
        if !fileManager.fileExists(atPath: targetWasm.path),
           let wasm = items.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".wasm") && !$0.lastPathComponent.lowercased().contains("side") }) {
            try fileManager.copyItem(at: wasm, to: targetWasm)
        }
    }

    // MARK: - HTTP Range 辅助

    private func resolveFinalURLAndLength(_ url: URL) async throws -> (URL, Int64) {
        var req = URLRequest(url: url, timeoutInterval: 60)
        req.httpMethod = "HEAD"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let finalURL = resp.url,
              resp.expectedContentLength > 64 else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw NSError(domain: "GodotWeb", code: code, userInfo: [
                NSLocalizedDescriptionKey: L("连接 Godot 官方模板失败（HTTP %lld），请检查网络后重试。", code)
            ])
        }
        return (finalURL, resp.expectedContentLength)
    }

    private func fetchRange(url: URL, start: Int64, end: Int64) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: 60)
        req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 206 || http.statusCode == 200 else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw NSError(domain: "GodotWeb", code: code, userInfo: [
                NSLocalizedDescriptionKey: L("分段下载 Godot 模板失败（HTTP %lld）。", code)
            ])
        }
        return data
    }

    private func downloadRangeToFile(
        url: URL,
        start: Int64,
        end: Int64,
        destination: URL,
        onProgress: @escaping @Sendable (Double) -> Void
    ) async throws {
        var req = URLRequest(url: url, timeoutInterval: 180)
        req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        req.cachePolicy = .reloadIgnoringLocalCacheData

        let (asyncBytes, resp) = try await URLSession.shared.bytes(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 206 || http.statusCode == 200 else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw NSError(domain: "GodotWeb", code: code, userInfo: [
                NSLocalizedDescriptionKey: L("下载 Godot Web 模板失败（HTTP %lld）。", code)
            ])
        }

        let expected = Double(max(1, end - start + 1))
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

    // MARK: - 远程 ZIP 索引与流式 Inflate

    private struct RemoteZipEntry {
        let compressionMethod: UInt16
        let compressedSize: UInt32
        let uncompressedSize: UInt32
        let localHeaderOffset: UInt32
    }

    private static func parseEOCD(_ tail: Data) throws -> (cdOffset: UInt32, cdSize: UInt32) {
        guard tail.count >= 22 else {
            throw NSError(domain: "GodotWeb", code: 20, userInfo: [NSLocalizedDescriptionKey: L("模板尾部数据不完整。")])
        }
        for i in stride(from: tail.count - 22, through: 0, by: -1) {
            if tail[i] == 0x50 && tail[i + 1] == 0x4B && tail[i + 2] == 0x05 && tail[i + 3] == 0x06 {
                let cdSize = readUInt32LE(tail, at: i + 12)
                let cdOffset = readUInt32LE(tail, at: i + 16)
                return (cdOffset, cdSize)
            }
        }
        throw NSError(domain: "GodotWeb", code: 21, userInfo: [NSLocalizedDescriptionKey: L("未在模板末尾找到 ZIP 目录索引。")])
    }

    private static func parseCentralDirectory(_ data: Data) -> [String: RemoteZipEntry] {
        var result: [String: RemoteZipEntry] = [:]
        var pos = 0
        while pos + 46 <= data.count {
            guard data[pos] == 0x50, data[pos + 1] == 0x4B, data[pos + 2] == 0x01, data[pos + 3] == 0x02 else {
                break
            }
            let method = readUInt16LE(data, at: pos + 10)
            let compSize = readUInt32LE(data, at: pos + 20)
            let uncompSize = readUInt32LE(data, at: pos + 24)
            let nameLen = Int(readUInt16LE(data, at: pos + 28))
            let extraLen = Int(readUInt16LE(data, at: pos + 30))
            let commentLen = Int(readUInt16LE(data, at: pos + 32))
            let localOffset = readUInt32LE(data, at: pos + 42)
            let nameStart = pos + 46
            let nameEnd = nameStart + nameLen
            guard nameEnd <= data.count else { break }

            if let name = String(data: data.subdata(in: nameStart..<nameEnd), encoding: .utf8) {
                result[name] = RemoteZipEntry(
                    compressionMethod: method,
                    compressedSize: compSize,
                    uncompressedSize: uncompSize,
                    localHeaderOffset: localOffset)
            }
            pos = nameEnd + extraLen + commentLen
        }
        return result
    }

    private static func inflateRawDeflateFile(from source: URL, to destination: URL, expectedSize: Int) throws {
        let compressed = try Data(contentsOf: source, options: .mappedIfSafe)
        let bufferCapacity = max(expectedSize, 1024 * 1024)
        var outData = Data(count: bufferCapacity)
        let decodedSize = outData.withUnsafeMutableBytes { dstPtr -> Int in
            compressed.withUnsafeBytes { srcPtr -> Int in
                guard let dstBase = dstPtr.bindMemory(to: UInt8.self).baseAddress,
                      let srcBase = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    dstBase, bufferCapacity,
                    srcBase, compressed.count,
                    nil,
                    COMPRESSION_ZLIB)
            }
        }
        guard decodedSize > 0 else {
            throw NSError(domain: "GodotWeb", code: 22, userInfo: [
                NSLocalizedDescriptionKey: L("解压 Godot Web 模板数据流失败。")
            ])
        }
        outData.count = decodedSize
        try outData.write(to: destination, options: .atomic)
    }

    private nonisolated static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private nonisolated static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private nonisolated static func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        UInt64(readUInt32LE(data, at: offset)) | (UInt64(readUInt32LE(data, at: offset + 4)) << 32)
    }
}
