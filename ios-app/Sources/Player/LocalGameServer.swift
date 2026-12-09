import Foundation
import Network
import Synchronization
import TsumigeyaCore

/// 仅监听本机回环 `127.0.0.1` 的轻量静态与桥接 HTTP 服务器。
/// 提供游戏静态资源（含 Range 音视频分段）、MV/MZ `save/` 存档读写桥接、
/// 实时翻译捕获接口以及 EasyRPG WASM 运行时与目录清单服务。
final class LocalGameServer: @unchecked Sendable {

    let contentRoot: URL
    let saveDirectory: URL
    let easyRPGRuntimeDir: URL?
    let sessionToken: String
    let onMissingTexts: (@Sendable ([String]) async -> [String: String]?)?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.yomex.tsumigeya.localserver", qos: .userInitiated)
    private(set) var port: UInt16 = 0

    init(
        contentRoot: URL,
        saveDirectory: URL,
        easyRPGRuntimeDir: URL? = nil,
        onMissingTexts: (@Sendable ([String]) async -> [String: String]?)? = nil
    ) {
        self.contentRoot = contentRoot.standardizedFileURL.resolvingSymlinksInPath()
        self.saveDirectory = saveDirectory.standardizedFileURL
        self.easyRPGRuntimeDir = easyRPGRuntimeDir?.standardizedFileURL
        self.sessionToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        self.onMissingTexts = onMissingTexts
    }

    func start() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: params)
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
                    let boundPort = listener.port?.rawValue ?? 0
                    self?.port = boundPort
                    finish(.success(boundPort))
                case .failed(let err):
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

    func stop() {
        listener?.cancel()
        listener = nil
    }

    // MARK: - 连接处理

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

            let headerDelimiter = Data([0x0D, 0x0A, 0x0D, 0x0A])
            if let range = accumulated.range(of: headerDelimiter) {
                let headerData = accumulated[..<range.lowerBound]
                let bodyStart = range.upperBound
                let contentLength = self.parseContentLength(headerData)
                if accumulated.count - bodyStart >= contentLength {
                    let body = accumulated[bodyStart..<(bodyStart + contentLength)]
                    self.processHTTPRequest(headerData: Data(headerData), body: Data(body), connection: connection)
                    return
                }
            }

            if isComplete {
                connection.cancel()
            } else if accumulated.count < 32 * 1024 * 1024 {
                self.receiveRequest(on: connection, buffer: accumulated)
            } else {
                self.sendResponse(status: "413 Payload Too Large", contentType: "text/plain", body: Data(), on: connection)
            }
        }
    }

    private func parseContentLength(_ headerData: Data) -> Int {
        guard let text = String(data: headerData, encoding: .utf8) else { return 0 }
        for line in text.components(separatedBy: "\r\n").dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                return Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        return 0
    }

    private func processHTTPRequest(headerData: Data, body: Data, connection: NWConnection) {
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            sendResponse(status: "400 Bad Request", contentType: "text/plain", body: Data(), on: connection)
            return
        }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendResponse(status: "400 Bad Request", contentType: "text/plain", body: Data(), on: connection)
            return
        }
        let tokens = requestLine.split(separator: " ")
        guard tokens.count >= 2 else {
            sendResponse(status: "400 Bad Request", contentType: "text/plain", body: Data(), on: connection)
            return
        }

        let method = String(tokens[0]).uppercased()
        let rawTarget = String(tokens[1])
        let pathOnly = rawTarget.split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 {
                headers[parts[0].trimmingCharacters(in: .whitespaces).lowercased()] = parts[1].trimmingCharacters(in: .whitespaces)
            }
        }

        if pathOnly.hasPrefix("/__tsumigeya__/") {
            handleBridgeRequest(method: method, path: pathOnly, headers: headers, body: body, connection: connection)
            return
        }

        guard method == "GET" || method == "HEAD" else {
            sendResponse(status: "405 Method Not Allowed", contentType: "text/plain", body: Data(), on: connection)
            return
        }

        serveStaticFile(path: pathOnly, headOnly: method == "HEAD", rangeHeader: headers["range"], on: connection)
    }

    // MARK: - 内部桥接路由

    private func handleBridgeRequest(
        method: String,
        path: String,
        headers: [String: String],
        body: Data,
        connection: NWConnection
    ) {
        // EasyRPG 静态宿主资源
        if path.hasPrefix("/__tsumigeya__/easyrpg/") {
            handleEasyRPGRoute(path: path, headOnly: method == "HEAD", rangeHeader: headers["range"], on: connection)
            return
        }

        guard headers["x-tsumigeya-token"] == sessionToken else {
            sendResponse(status: "403 Forbidden", contentType: "text/plain", body: Data("Forbidden".utf8), on: connection)
            return
        }

        if path == "/__tsumigeya__/save/list" && method == "GET" {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: saveDirectory.path)) ?? []
            let safe = names.filter { Self.isSafeSaveFileName($0) }.sorted()
            let json = (try? JSONEncoder().encode(safe)) ?? Data("[]".utf8)
            sendResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: json, on: connection)
            return
        }

        if path.hasPrefix("/__tsumigeya__/save/") {
            let rawName = String(path.dropFirst("/__tsumigeya__/save/".count))
            let name = rawName.removingPercentEncoding ?? rawName
            guard Self.isSafeSaveFileName(name) else {
                sendResponse(status: "400 Bad Request", contentType: "text/plain", body: Data("Invalid name".utf8), on: connection)
                return
            }
            let target = saveDirectory.appendingPathComponent(name)

            switch method {
            case "GET":
                if let data = try? Data(contentsOf: target) {
                    sendResponse(status: "200 OK", contentType: "application/octet-stream", body: data, on: connection)
                } else {
                    sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
                }
            case "PUT", "POST":
                do {
                    try FileManager.default.createDirectory(at: saveDirectory, withIntermediateDirectories: true)
                    try body.write(to: target, options: .atomic)
                    sendResponse(status: "200 OK", contentType: "application/json", body: Data("{\"ok\":true}".utf8), on: connection)
                } catch {
                    sendResponse(status: "500 Internal Server Error", contentType: "text/plain", body: Data(error.localizedDescription.utf8), on: connection)
                }
            case "DELETE":
                try? FileManager.default.removeItem(at: target)
                sendResponse(status: "200 OK", contentType: "application/json", body: Data("{\"ok\":true}".utf8), on: connection)
            default:
                sendResponse(status: "405 Method Not Allowed", contentType: "text/plain", body: Data(), on: connection)
            }
            return
        }

        if path == "/__tsumigeya__/assist/missing" && method == "POST" {
            guard let texts = try? JSONDecoder().decode([String].self, from: body), !texts.isEmpty else {
                sendResponse(status: "200 OK", contentType: "application/json", body: Data("{}".utf8), on: connection)
                return
            }
            guard let handler = onMissingTexts else {
                sendResponse(status: "200 OK", contentType: "application/json", body: Data("{}".utf8), on: connection)
                return
            }
            Task {
                let updated = await handler(texts) ?? [:]
                let json = (try? JSONEncoder().encode(updated)) ?? Data("{}".utf8)
                self.sendResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: json, on: connection)
            }
            return
        }

        sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
    }

    private func handleEasyRPGRoute(path: String, headOnly: Bool, rangeHeader: String?, on connection: NWConnection) {
        let suffix = String(path.dropFirst("/__tsumigeya__/easyrpg/".count))
        if suffix == "index.html" {
            if let url = Bundle.main.url(forResource: "easyrpg-shell", withExtension: "html"),
               let data = try? Data(contentsOf: url) {
                sendResponse(status: "200 OK", contentType: "text/html; charset=utf-8", body: headOnly ? Data() : data, on: connection)
                return
            }
        }
        if suffix == "index.json" || suffix == "games/default/index.json" {
            let manifest = buildEasyRPGIndexJSON()
            sendResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: headOnly ? Data() : manifest, on: connection)
            return
        }
        if suffix.hasPrefix("games/default/") {
            let relPath = String(suffix.dropFirst("games/default/".count))
            serveStaticFile(path: "/\(relPath)", headOnly: headOnly, rangeHeader: rangeHeader, on: connection)
            return
        }
        if let dir = easyRPGRuntimeDir, (suffix == "index.js" || suffix == "index.wasm") {
            let fileURL = dir.appendingPathComponent(suffix)
            if let data = try? Data(contentsOf: fileURL) {
                let mime = suffix.hasSuffix(".wasm") ? "application/wasm" : "application/javascript; charset=utf-8"
                sendResponse(status: "200 OK", contentType: mime, body: headOnly ? Data() : data, on: connection)
                return
            }
        }
        sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
    }

    private static let easyRPGMediaExtensions: Set<String> = [
        "png", "bmp", "xyz",
        "wav", "mid", "midi", "mp3", "ogg", "opus", "flac",
        "mpg", "avi"
    ]

    private func buildEasyRPGIndexJSON() -> Data {
        let rootCache = buildEasyRPGDirNode(at: contentRoot, isRoot: true)
        let payload: [String: Any] = [
            "cache": rootCache,
            "metadata": ["version": 2]
        ]
        return (try? JSONSerialization.data(withJSONObject: payload))
            ?? Data("{\"cache\":{},\"metadata\":{\"version\":2}}".utf8)
    }

    private func buildEasyRPGDirNode(at directory: URL, isRoot: Bool) -> [String: Any] {
        var node: [String: Any] = isRoot ? [:] : ["_dirname": directory.lastPathComponent]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return node
        }
        for url in entries {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
            let name = url.lastPathComponent
            if values?.isDirectory == true {
                node[name.lowercased()] = buildEasyRPGDirNode(at: url, isRoot: false)
            } else if values?.isRegularFile == true {
                let ext = url.pathExtension.lowercased()
                let key = Self.easyRPGMediaExtensions.contains(ext)
                    ? url.deletingPathExtension().lastPathComponent.lowercased()
                    : name.lowercased()
                node[key] = name
            }
        }
        return node
    }

    // MARK: - 静态文件服务

    private func serveStaticFile(path: String, headOnly: Bool, rangeHeader: String?, on connection: NWConnection) {
        let decoded = path.removingPercentEncoding ?? path
        let relative = decoded.hasPrefix("/") ? String(decoded.dropFirst()) : decoded
        let targetRel = relative.isEmpty ? "index.html" : relative

        let fileURL = contentRoot.appendingPathComponent(targetRel).standardizedFileURL.resolvingSymlinksInPath()
        let rootPath = contentRoot.path
        guard fileURL.path == rootPath || fileURL.path.hasPrefix(rootPath + "/") else {
            sendResponse(status: "403 Forbidden", contentType: "text/plain", body: Data(), on: connection)
            return
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue else {
            sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
            return
        }

        guard let data = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else {
            sendResponse(status: "500 Internal Server Error", contentType: "text/plain", body: Data(), on: connection)
            return
        }

        let mime = Self.mimeType(for: fileURL.pathExtension.lowercased())

        if let rangeHeader, let slice = parseByteRange(rangeHeader, total: data.count) {
            let chunk = headOnly ? Data() : data.subdata(in: slice.lowerBound..<(slice.upperBound + 1))
            let extra = [
                "Accept-Ranges: bytes",
                "Content-Range: bytes \(slice.lowerBound)-\(slice.upperBound)/\(data.count)",
            ]
            sendResponse(
                status: "206 Partial Content",
                contentType: mime,
                body: chunk,
                declaredLength: slice.upperBound - slice.lowerBound + 1,
                extraHeaders: extra,
                on: connection)
            return
        }

        sendResponse(
            status: "200 OK",
            contentType: mime,
            body: headOnly ? Data() : data,
            declaredLength: data.count,
            extraHeaders: ["Accept-Ranges: bytes", "Cache-Control: no-store"],
            on: connection)
    }

    private func parseByteRange(_ header: String, total: Int) -> ClosedRange<Int>? {
        guard total > 0, header.lowercased().hasPrefix("bytes=") else { return nil }
        let spec = String(header.dropFirst(6)).split(separator: ",").first.map(String.init) ?? ""
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return nil }
        let start = Int(parts[0]) ?? 0
        let end = parts[1].isEmpty ? (total - 1) : (Int(parts[1]) ?? (total - 1))
        guard start >= 0, start <= end, end < total else { return nil }
        return start...end
    }

    private func sendResponse(
        status: String,
        contentType: String,
        body: Data,
        declaredLength: Int? = nil,
        extraHeaders: [String] = [],
        on connection: NWConnection
    ) {
        var headerLines = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(declaredLength ?? body.count)",
            "Connection: close",
        ]
        headerLines.append(contentsOf: extraHeaders)
        var payload = Data((headerLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        payload.append(body)

        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func isSafeSaveFileName(_ name: String) -> Bool {
        guard !name.isEmpty,
              !name.hasPrefix("."),
              !name.contains("/"),
              !name.contains("\\"),
              !name.contains(".."),
              !name.hasSuffix(".tsumigeya-bak") else { return false }
        return !name.utf8.contains { $0 < 0x20 || $0 == 0x7F }
    }

    private static func mimeType(for ext: String) -> String {
        switch ext {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs", "cjs": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "wasm": return "application/wasm"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "svg": return "image/svg+xml"
        case "ogg", "oga": return "audio/ogg"
        case "m4a": return "audio/mp4"
        case "mp3": return "audio/mpeg"
        case "wav": return "audio/wav"
        case "mp4", "m4v": return "video/mp4"
        case "webm": return "video/webm"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        case "txt", "ks", "tjs", "ini": return "text/plain; charset=utf-8"
        default: return "application/octet-stream"
        }
    }
}
