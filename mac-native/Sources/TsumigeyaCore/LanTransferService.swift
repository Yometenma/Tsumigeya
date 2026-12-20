// Mac ↔ iOS 局域网零配置互传（基于原生 Network.framework Bonjour + HTTP + 6 位 PIN 配对）。
// 支持双端发现、游戏列表浏览、游戏目录流式打包传输以及基于 SaveArchiveIO 的安全存档双向同步。
import Darwin
import Foundation
import Network
import Synchronization

public struct LanSharedGame: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let engine: String
    public let dlsiteCode: String?
    public let hasSaves: Bool
    public let iosCompatible: Bool

    public init(
        id: String,
        title: String,
        engine: String,
        dlsiteCode: String? = nil,
        hasSaves: Bool = false,
        iosCompatible: Bool = false
    ) {
        self.id = id
        self.title = title
        self.engine = engine
        self.dlsiteCode = dlsiteCode
        self.hasSaves = hasSaves
        self.iosCompatible = iosCompatible
    }

    public static func isIOSCompatibleEngine(_ engine: String) -> Bool {
        switch WineRuntime.canonicalEngine(engine) {
        case "nwjs", "tyrano", "easyrpg", "mkxpz", "nscripter", "renpy", "godot", "kirikiri", "ruffle":
            return true
        default:
            return false
        }
    }
}

public struct LanPeerInfo: Codable, Sendable, Equatable {
    public let deviceName: String
    public let platform: String
    public let protocolVersion: Int
    public let games: [LanSharedGame]

    public init(
        deviceName: String,
        platform: String,
        protocolVersion: Int = 1,
        games: [LanSharedGame]
    ) {
        self.deviceName = deviceName
        self.platform = platform
        self.protocolVersion = protocolVersion
        self.games = games
    }
}

public struct LanDiscoveredPeer: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let host: String?
    public let port: UInt16?

    public init(id: String, name: String, host: String? = nil, port: UInt16? = nil) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
    }
}

public enum LanTransferError: Error, LocalizedError, Sendable {
    case invalidAddress
    case unauthorized
    case serverError(String)
    case gameNotFound
    case saveTransferFailed(String)
    case packagingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidAddress:
            return L10n.string("无效的局域网地址或端口。")
        case .unauthorized:
            return L10n.string("配对码不正确，请核对发送端显示的 6 位数字。")
        case .serverError(let detail):
            return String(format: L10n.string("对端服务返回错误：%@"), detail)
        case .gameNotFound:
            return L10n.string("对端游戏库中找不到对应作品。")
        case .saveTransferFailed(let detail):
            return String(format: L10n.string("存档同步失败：%@"), detail)
        case .packagingFailed(let detail):
            return String(format: L10n.string("打包游戏失败：%@"), detail)
        }
    }
}

public enum LanNetworkInfo {
    public static let bonjourServiceType = "_tsumigeya._tcp"

    public static func generatePIN() -> String {
        String(format: "%06d", Int.random(in: 0...999_999))
    }

    /// 枚举本机活跃的非回环 IPv4 地址（优先 Wi-Fi `en0` / 有线 `en*`）。
    public static func localIPv4Addresses() -> [String] {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var preferred: [String] = []
        var others: [String] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let addr = current.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET) else { continue }

            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(
                addr,
                socklen_t(addr.pointee.sa_len),
                &hostBuffer,
                socklen_t(hostBuffer.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard result == 0 else { continue }
            let ipBytes = hostBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            let ip = String(decoding: ipBytes, as: UTF8.self)
            guard !ip.hasPrefix("169.254."), !ip.isEmpty else { continue }
            let ifName = String(cString: current.pointee.ifa_name)
            if ifName.hasPrefix("en") {
                if !preferred.contains(ip) { preferred.append(ip) }
            } else if !others.contains(ip) {
                others.append(ip)
            }
        }
        return preferred + others
    }
}

// MARK: - 局域网服务端

public final class LanTransferServer: @unchecked Sendable {
    public struct GameSnapshot: Sendable {
        public let record: GameRecord
        public let dlsiteCode: String?
        public let isRunning: Bool
        public let winePrefix: String?

        public init(
            record: GameRecord,
            dlsiteCode: String? = nil,
            isRunning: Bool = false,
            winePrefix: String? = nil
        ) {
            self.record = record
            self.dlsiteCode = dlsiteCode
            self.isRunning = isRunning
            self.winePrefix = winePrefix
        }
    }

    private static let streamChunkSize = 256 * 1024
    private static let maxSaveUploadBytes = 128 * 1024 * 1024

    public let deviceName: String
    public let platform: String
    public let pin: String
    public private(set) var port: UInt16 = 0

    private let gamesProvider: @Sendable () -> [GameSnapshot]
    private let onSaveImported: (@Sendable (String) -> Void)?
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.yomex.tsumigeya.lantransfer.server", qos: .userInitiated)

    public init(
        deviceName: String,
        platform: String,
        pin: String = LanNetworkInfo.generatePIN(),
        gamesProvider: @escaping @Sendable () -> [GameSnapshot],
        onSaveImported: (@Sendable (String) -> Void)? = nil
    ) {
        self.deviceName = deviceName
        self.platform = platform
        self.pin = pin
        self.gamesProvider = gamesProvider
        self.onSaveImported = onSaveImported
    }

    public func start(advertiseBonjour: Bool = true, preferredPort: UInt16? = nil) async throws -> UInt16 {
        let params = NWParameters.tcp
        let listener: NWListener
        if let preferredPort, let nwPort = NWEndpoint.Port(rawValue: preferredPort) {
            listener = try NWListener(using: params, on: nwPort)
        } else {
            listener = try NWListener(using: params)
        }
        if advertiseBonjour {
            listener.service = NWListener.Service(name: deviceName, type: LanNetworkInfo.bonjourServiceType)
        }
        self.listener = listener

        return try await withCheckedThrowingContinuation { continuation in
            let resumed = Mutex(false)
            let finish: @Sendable (Result<UInt16, Error>) -> Void = { result in
                let shouldResume = resumed.withLock { flag -> Bool in
                    if flag { return false }
                    flag = true
                    return true
                }
                guard shouldResume else { return }
                continuation.resume(with: result)
            }

            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    let bound = listener.port?.rawValue ?? 0
                    self?.port = bound
                    finish(.success(bound))
                case .failed(let err):
                    listener.cancel()
                    if self?.listener === listener { self?.listener = nil }
                    finish(.failure(err))
                case .cancelled:
                    finish(.failure(CancellationError()))
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }
            listener.start(queue: queue)
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        port = 0
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
        receiveRequest(on: connection, buffer: Data())
    }

    private func receiveRequest(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            if error != nil {
                connection.cancel()
                return
            }
            var accumulated = buffer
            if let data { accumulated.append(data) }

            let delimiter = Data([0x0D, 0x0A, 0x0D, 0x0A])
            if let range = accumulated.range(of: delimiter) {
                let headerData = Data(accumulated[..<range.lowerBound])
                let bodyStart = range.upperBound
                let contentLength = Self.parseContentLength(headerData)
                guard contentLength <= Self.maxSaveUploadBytes else {
                    self.sendResponse(status: "413 Payload Too Large", contentType: "text/plain", body: Data("Payload too large".utf8), on: connection)
                    return
                }
                if accumulated.count - bodyStart >= contentLength {
                    let body = Data(accumulated[bodyStart..<(bodyStart + contentLength)])
                    self.dispatchRequest(headerData: headerData, body: body, connection: connection)
                    return
                }
            }

            if isComplete {
                connection.cancel()
            } else if accumulated.count < Self.maxSaveUploadBytes + 65536 {
                self.receiveRequest(on: connection, buffer: accumulated)
            } else {
                self.sendResponse(status: "413 Payload Too Large", contentType: "text/plain", body: Data(), on: connection)
            }
        }
    }

    private func dispatchRequest(headerData: Data, body: Data, connection: NWConnection) {
        guard let headerText = String(data: headerData, encoding: .utf8),
              let firstLine = headerText.components(separatedBy: "\r\n").first else {
            sendResponse(status: "400 Bad Request", contentType: "text/plain", body: Data(), on: connection)
            return
        }
        let tokens = firstLine.split(separator: " ")
        guard tokens.count >= 2 else {
            sendResponse(status: "400 Bad Request", contentType: "text/plain", body: Data(), on: connection)
            return
        }

        let method = String(tokens[0]).uppercased()
        let rawTarget = String(tokens[1])
        let pathOnly = rawTarget.split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"

        var headers: [String: String] = [:]
        for line in headerText.components(separatedBy: "\r\n").dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 {
                headers[parts[0].trimmingCharacters(in: .whitespaces).lowercased()] = parts[1].trimmingCharacters(in: .whitespaces)
            }
        }

        guard headers["x-tsumigeya-pin"] == pin else {
            sendResponse(status: "403 Forbidden", contentType: "text/plain; charset=utf-8", body: Data("Invalid PIN".utf8), on: connection)
            return
        }

        if pathOnly == "/api/v1/info" && method == "GET" {
            let snapshots = gamesProvider()
            let sharedGames = snapshots.map { snap -> LanSharedGame in
                let listing = SaveStore.list(
                    gamePath: snap.record.gamePath,
                    engine: snap.record.gameEngine,
                    overrideDirectory: snap.record.saveDirectoryOverride,
                    winePrefix: snap.winePrefix,
                    gameTitle: snap.record.gameTitle
                )
                return LanSharedGame(
                    id: snap.record.id,
                    title: snap.record.gameTitle,
                    engine: snap.record.gameEngine,
                    dlsiteCode: snap.dlsiteCode,
                    hasSaves: listing.hasSaves,
                    iosCompatible: LanSharedGame.isIOSCompatibleEngine(snap.record.gameEngine)
                )
            }
            let info = LanPeerInfo(deviceName: deviceName, platform: platform, games: sharedGames)
            let json = (try? JSONEncoder().encode(info)) ?? Data("{}".utf8)
            sendResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: json, on: connection)
            return
        }

        if pathOnly.hasPrefix("/api/v1/games/") {
            let suffix = String(pathOnly.dropFirst("/api/v1/games/".count))
            let parts = suffix.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else {
                sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
                return
            }
            let gameID = parts[0].removingPercentEncoding ?? parts[0]
            let action = parts[1]
            let snapshots = gamesProvider()
            guard let snap = snapshots.first(where: { $0.record.id == gameID }) else {
                sendResponse(status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("Game not found".utf8), on: connection)
                return
            }

            switch (method, action) {
            case ("GET", "save.zip"):
                handleExportSave(snapshot: snap, on: connection)
            case ("POST", "save.zip"):
                handleImportSave(snapshot: snap, body: body, on: connection)
            case ("GET", "game.zip"):
                handleExportGame(snapshot: snap, on: connection)
            default:
                sendResponse(status: "405 Method Not Allowed", contentType: "text/plain", body: Data(), on: connection)
            }
            return
        }

        sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
    }

    private func handleExportSave(snapshot: GameSnapshot, on connection: NWConnection) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-lan-save-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let result = SaveArchiveIO.export(
            gamePath: snapshot.record.gamePath,
            engine: snapshot.record.gameEngine,
            gameTitle: snapshot.record.gameTitle,
            outputDir: tempDir.path,
            isRunning: snapshot.isRunning,
            overrideDirectory: snapshot.record.saveDirectoryOverride,
            winePrefix: snapshot.winePrefix
        )
        switch result {
        case .success(let exported):
            let url = URL(fileURLWithPath: exported.archivePath)
            let data = (try? Data(contentsOf: url)) ?? Data()
            try? FileManager.default.removeItem(at: tempDir)
            sendResponse(status: "200 OK", contentType: "application/zip", body: data, on: connection)
        case .failure(let err):
            try? FileManager.default.removeItem(at: tempDir)
            sendResponse(status: "409 Conflict", contentType: "text/plain; charset=utf-8", body: Data(err.message.utf8), on: connection)
        }
    }

    private func handleImportSave(snapshot: GameSnapshot, body: Data, on connection: NWConnection) {
        let tempZip = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-lan-in-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: tempZip) }
        do {
            try body.write(to: tempZip, options: .atomic)
        } catch {
            sendResponse(status: "500 Internal Server Error", contentType: "text/plain; charset=utf-8", body: Data(error.localizedDescription.utf8), on: connection)
            return
        }
        let result = SaveArchiveIO.importArchive(
            archivePath: tempZip.path,
            gamePath: snapshot.record.gamePath,
            engine: snapshot.record.gameEngine,
            overrideDirectory: snapshot.record.saveDirectoryOverride,
            winePrefix: snapshot.winePrefix,
            gameTitle: snapshot.record.gameTitle,
            isRunning: snapshot.isRunning
        )
        switch result {
        case .success(let imported):
            onSaveImported?(snapshot.record.id)
            let payload = Data("{\"imported\":\(imported.files.count)}".utf8)
            sendResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: payload, on: connection)
        case .failure(let err):
            sendResponse(status: "409 Conflict", contentType: "text/plain; charset=utf-8", body: Data(err.message.utf8), on: connection)
        }
    }

    private func handleExportGame(snapshot: GameSnapshot, on connection: NWConnection) {
        let folder = DetectPath.gameDirForFiles(snapshot.record.gamePath)
        let folderURL = URL(fileURLWithPath: folder, isDirectory: true)
        let tempZip = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-lan-game-\(UUID().uuidString).zip")
        do {
            try Self.writeStreamingDirectoryZip(from: folderURL, to: tempZip)
            let size = (try? tempZip.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            streamFileAndCleanup(fileURL: tempZip, totalLength: size, contentType: "application/zip", on: connection)
        } catch {
            try? FileManager.default.removeItem(at: tempZip)
            sendResponse(status: "500 Internal Server Error", contentType: "text/plain; charset=utf-8", body: Data(error.localizedDescription.utf8), on: connection)
        }
    }

    private func streamFileAndCleanup(
        fileURL: URL,
        totalLength: Int,
        contentType: String,
        on connection: NWConnection
    ) {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            try? FileManager.default.removeItem(at: fileURL)
            sendResponse(status: "500 Internal Server Error", contentType: "text/plain", body: Data(), on: connection)
            return
        }
        let header = Data((
            "HTTP/1.1 200 OK\r\n" +
            "Content-Type: \(contentType)\r\n" +
            "Content-Length: \(totalLength)\r\n" +
            "Connection: close\r\n\r\n"
        ).utf8)
        connection.send(content: header, completion: .contentProcessed { [weak self] err in
            guard let self, err == nil else {
                try? handle.close()
                try? FileManager.default.removeItem(at: fileURL)
                connection.cancel()
                return
            }
            self.sendNextChunk(handle: handle, remaining: totalLength, fileURL: fileURL, on: connection)
        })
    }

    private func sendNextChunk(
        handle: FileHandle,
        remaining: Int,
        fileURL: URL,
        on connection: NWConnection
    ) {
        guard remaining > 0 else {
            try? handle.close()
            try? FileManager.default.removeItem(at: fileURL)
            connection.cancel()
            return
        }
        let toRead = min(remaining, Self.streamChunkSize)
        guard let chunk = try? handle.read(upToCount: toRead), !chunk.isEmpty else {
            try? handle.close()
            try? FileManager.default.removeItem(at: fileURL)
            connection.cancel()
            return
        }
        let nextRemaining = remaining - chunk.count
        connection.send(content: chunk, completion: .contentProcessed { [weak self] err in
            guard let self, err == nil else {
                try? handle.close()
                try? FileManager.default.removeItem(at: fileURL)
                connection.cancel()
                return
            }
            self.sendNextChunk(handle: handle, remaining: nextRemaining, fileURL: fileURL, on: connection)
        })
    }

    private func sendResponse(status: String, contentType: String, body: Data, on connection: NWConnection) {
        var packet = Data((
            "HTTP/1.1 \(status)\r\n" +
            "Content-Type: \(contentType)\r\n" +
            "Content-Length: \(body.count)\r\n" +
            "Connection: close\r\n\r\n"
        ).utf8)
        packet.append(body)
        connection.send(content: packet, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func parseContentLength(_ headerData: Data) -> Int {
        guard let text = String(data: headerData, encoding: .utf8) else { return 0 }
        for line in text.components(separatedBy: "\r\n").dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                return Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        return 0
    }

    /// 流式 STORE 模式 ZIP 打包（边读边写不爆内存，显式置位 UTF-8 标志 0x0800，跳过符号链接与 `.tsumigeya-bak`）。
    public static func writeStreamingDirectoryZip(
        from directoryURL: URL,
        to destinationURL: URL,
        fileManager: FileManager = .default
    ) throws {
        let rootURL = directoryURL.standardizedFileURL.resolvingSymlinksInPath()
        let prefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) else {
            throw LanTransferError.packagingFailed("无法枚举游戏目录")
        }

        var files: [(relPath: String, url: URL, size: UInt32)] = []
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values?.isRegularFile == true, values?.isSymbolicLink != true else { continue }
            let resolved = fileURL.standardizedFileURL.resolvingSymlinksInPath().path
            guard resolved.hasPrefix(prefix) else { continue }
            let rel = String(resolved.dropFirst(prefix.count))
            if rel.hasPrefix(".DS_Store") || rel.contains("/.DS_Store") || rel.hasSuffix(".tsumigeya-bak") {
                continue
            }
            guard (try? Extract.assertSafeEntry(rel)) != nil else { continue }
            let size = UInt64(values?.fileSize ?? 0)
            guard size <= UInt64(UInt32.max) else {
                throw LanTransferError.packagingFailed("单文件超过 4GB ZIP 限制：\(rel)")
            }
            files.append((relPath: rel, url: fileURL, size: UInt32(size)))
        }

        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        fileManager.createFile(atPath: destinationURL.path, contents: nil)
        let out = try FileHandle(forWritingTo: destinationURL)
        defer { try? out.close() }

        struct CentralEntry {
            let pathBytes: [UInt8]
            let crc: UInt32
            let size: UInt32
            let offset: UInt32
        }
        var central: [CentralEntry] = []
        var offset: UInt64 = 0

        for item in files {
            let crc = try streamingCRC32(of: item.url)
            let pathBytes = Array(item.relPath.utf8)
            guard offset <= UInt64(UInt32.max) else {
                throw LanTransferError.packagingFailed("归档总大小超过 4GB ZIP 限制")
            }
            let entryOffset = UInt32(offset)

            var header = Data()
            header.append(contentsOf: [0x50, 0x4B, 0x03, 0x04])
            appendLE16(20, to: &header)
            appendLE16(0x0800, to: &header)
            appendLE16(0, to: &header)
            appendLE16(0, to: &header)
            appendLE16(0, to: &header)
            appendLE32(crc, to: &header)
            appendLE32(item.size, to: &header)
            appendLE32(item.size, to: &header)
            appendLE16(UInt16(pathBytes.count), to: &header)
            appendLE16(0, to: &header)
            header.append(contentsOf: pathBytes)
            try out.write(contentsOf: header)
            offset += UInt64(header.count)

            let reader = try FileHandle(forReadingFrom: item.url)
            defer { try? reader.close() }
            while let chunk = try reader.read(upToCount: streamChunkSize), !chunk.isEmpty {
                try out.write(contentsOf: chunk)
                offset += UInt64(chunk.count)
            }

            central.append(CentralEntry(pathBytes: pathBytes, crc: crc, size: item.size, offset: entryOffset))
        }

        guard offset <= UInt64(UInt32.max) else {
            throw LanTransferError.packagingFailed("归档总大小超过 4GB ZIP 限制")
        }
        let centralOffset = UInt32(offset)
        var centralData = Data()
        for rec in central {
            centralData.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])
            appendLE16(20, to: &centralData)
            appendLE16(20, to: &centralData)
            appendLE16(0x0800, to: &centralData)
            appendLE16(0, to: &centralData)
            appendLE16(0, to: &centralData)
            appendLE16(0, to: &centralData)
            appendLE32(rec.crc, to: &centralData)
            appendLE32(rec.size, to: &centralData)
            appendLE32(rec.size, to: &centralData)
            appendLE16(UInt16(rec.pathBytes.count), to: &centralData)
            appendLE16(0, to: &centralData)
            appendLE16(0, to: &centralData)
            appendLE16(0, to: &centralData)
            appendLE16(0, to: &centralData)
            appendLE32(0, to: &centralData)
            appendLE32(rec.offset, to: &centralData)
            centralData.append(contentsOf: rec.pathBytes)
        }
        try out.write(contentsOf: centralData)

        var eocd = Data()
        eocd.append(contentsOf: [0x50, 0x4B, 0x05, 0x06])
        appendLE16(0, to: &eocd)
        appendLE16(0, to: &eocd)
        appendLE16(UInt16(central.count), to: &eocd)
        appendLE16(UInt16(central.count), to: &eocd)
        appendLE32(UInt32(centralData.count), to: &eocd)
        appendLE32(centralOffset, to: &eocd)
        appendLE16(0, to: &eocd)
        try out.write(contentsOf: eocd)
    }

    private static let crc32Table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    private static func streamingCRC32(of url: URL) throws -> UInt32 {
        let reader = try FileHandle(forReadingFrom: url)
        defer { try? reader.close() }
        var crc: UInt32 = 0xFFFF_FFFF
        while let chunk = try reader.read(upToCount: streamChunkSize), !chunk.isEmpty {
            for byte in chunk {
                crc = crc32Table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static func appendLE16(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private static func appendLE32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }
}

// MARK: - Bonjour 发现与 HTTP 客户端

public final class LanTransferBrowser: @unchecked Sendable {
    private var browser: NWBrowser?
    private let queue = DispatchQueue(label: "com.yomex.tsumigeya.lantransfer.browser", qos: .userInitiated)
    private let onUpdate: @Sendable ([LanDiscoveredPeer]) -> Void

    public init(onUpdate: @escaping @Sendable ([LanDiscoveredPeer]) -> Void) {
        self.onUpdate = onUpdate
    }

    public func start() {
        let descriptor = NWBrowser.Descriptor.bonjour(type: LanNetworkInfo.bonjourServiceType, domain: "local.")
        let params = NWParameters()
        params.includePeerToPeer = true
        let browser = NWBrowser(for: descriptor, using: params)
        self.browser = browser

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            let peers = results.compactMap { result -> LanDiscoveredPeer? in
                guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                return LanDiscoveredPeer(id: name, name: name)
            }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            self.onUpdate(peers)
        }
        browser.start(queue: queue)
    }

    public func stop() {
        browser?.cancel()
        browser = nil
    }
}

public enum LanTransferClient {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 1800
        return URLSession(configuration: config)
    }()

    private static func makeURL(host: String, port: UInt16, path: String) throws -> URL {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanHost.isEmpty, port > 0,
              let url = URL(string: "http://\(cleanHost):\(port)\(path)") else {
            throw LanTransferError.invalidAddress
        }
        return url
    }

    public static func fetchInfo(host: String, port: UInt16, pin: String) async throws -> LanPeerInfo {
        let url = try makeURL(host: host, port: port, path: "/api/v1/info")
        var req = URLRequest(url: url)
        req.setValue(pin, forHTTPHeaderField: "X-Tsumigeya-PIN")
        let (data, response) = try await session.data(for: req)
        try validateHTTP(response: response, body: data)
        return try JSONDecoder().decode(LanPeerInfo.self, from: data)
    }

    public static func downloadSaveZip(
        host: String,
        port: UInt16,
        pin: String,
        gameID: String,
        to destination: URL
    ) async throws {
        let encodedID = gameID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? gameID
        let url = try makeURL(host: host, port: port, path: "/api/v1/games/\(encodedID)/save.zip")
        var req = URLRequest(url: url)
        req.setValue(pin, forHTTPHeaderField: "X-Tsumigeya-PIN")
        let (data, response) = try await session.data(for: req)
        try validateHTTP(response: response, body: data)
        try data.write(to: destination, options: .atomic)
    }

    public static func uploadSaveZip(
        host: String,
        port: UInt16,
        pin: String,
        gameID: String,
        archiveURL: URL
    ) async throws -> Int {
        let encodedID = gameID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? gameID
        let url = try makeURL(host: host, port: port, path: "/api/v1/games/\(encodedID)/save.zip")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(pin, forHTTPHeaderField: "X-Tsumigeya-PIN")
        req.setValue("application/zip", forHTTPHeaderField: "Content-Type")
        let body = try Data(contentsOf: archiveURL)
        let (data, response) = try await session.upload(for: req, from: body)
        try validateHTTP(response: response, body: data)
        if let json = try? JSONDecoder().decode([String: Int].self, from: data),
           let imported = json["imported"] {
            return imported
        }
        return 0
    }

    public static func downloadGameZip(
        host: String,
        port: UInt16,
        pin: String,
        gameID: String,
        to destination: URL
    ) async throws {
        let encodedID = gameID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? gameID
        let url = try makeURL(host: host, port: port, path: "/api/v1/games/\(encodedID)/game.zip")
        var req = URLRequest(url: url)
        req.setValue(pin, forHTTPHeaderField: "X-Tsumigeya-PIN")
        let (tempURL, response) = try await session.download(for: req)
        defer { try? FileManager.default.removeItem(at: tempURL) }
        try validateHTTP(response: response, body: Data())
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.moveItem(at: tempURL, to: destination)
    }

    private static func validateHTTP(response: URLResponse, body: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw LanTransferError.serverError("无有效 HTTP 响应")
        }
        switch http.statusCode {
        case 200...299:
            return
        case 403:
            throw LanTransferError.unauthorized
        case 404:
            throw LanTransferError.gameNotFound
        default:
            let detail = String(data: body, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw LanTransferError.serverError(detail?.isEmpty == false ? detail! : "HTTP \(http.statusCode)")
        }
    }
}
