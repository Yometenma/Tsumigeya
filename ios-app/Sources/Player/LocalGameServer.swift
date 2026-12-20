import Foundation
import Network
import Synchronization
import TsumigeyaCore

/// 仅监听本机回环 `127.0.0.1` 的轻量静态与桥接 HTTP 服务器。
/// 提供游戏静态资源（含 Range 分段、大文件流式发送、ASAR 零解包直读与 `.gz`/`.br` 编码）、
/// MV/MZ `save/` 存档读写桥接、实时翻译捕获接口以及 EasyRPG WASM 运行时服务。
final class LocalGameServer: @unchecked Sendable {

    private static let streamingThreshold = 2 * 1024 * 1024
    private static let streamingChunkSize = 256 * 1024

    let contentRoot: URL
    let saveDirectory: URL
    let easyRPGRuntimeDir: URL?
    let renPyRuntimeDir: URL?
    let renPyGameZipURL: URL?
    let godotRuntimeDir: URL?
    let godotPackInfo: GodotPackInfo?
    let ruffleRuntimeDir: URL?
    let ruffleSWFFile: String?
    let asarArchiveURL: URL?
    let preferredPort: UInt16?
    let crossOriginIsolated: Bool
    let sessionToken: String
    let onMissingTexts: (@Sendable ([String]) async -> [String: String]?)?

    private let asarArchive: AsarArchive?
    private let asarLowerIndex: [String: AsarEntry]
    private let asarUnpackedRoot: URL?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.yomex.tsumigeya.localserver", qos: .userInitiated)
    private(set) var port: UInt16 = 0

    /// 按游戏标识派生稳定的回环端口，确保 IndexedDB 存档在重启后保持同一 Origin。
    static func stablePort(for seed: String) -> UInt16 {
        var hash: UInt64 = 14695981039346656037
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return UInt16(20000 + (hash % 30000))
    }

    init(
        contentRoot: URL,
        saveDirectory: URL,
        easyRPGRuntimeDir: URL? = nil,
        renPyRuntimeDir: URL? = nil,
        renPyGameZipURL: URL? = nil,
        godotRuntimeDir: URL? = nil,
        godotPackInfo: GodotPackInfo? = nil,
        ruffleRuntimeDir: URL? = nil,
        ruffleSWFFile: String? = nil,
        asarArchiveURL: URL? = nil,
        preferredPort: UInt16? = nil,
        crossOriginIsolated: Bool = false,
        onMissingTexts: (@Sendable ([String]) async -> [String: String]?)? = nil
    ) {
        self.contentRoot = contentRoot.standardizedFileURL.resolvingSymlinksInPath()
        self.saveDirectory = saveDirectory.standardizedFileURL
        self.easyRPGRuntimeDir = easyRPGRuntimeDir?.standardizedFileURL
        self.renPyRuntimeDir = renPyRuntimeDir?.standardizedFileURL.resolvingSymlinksInPath()
        self.renPyGameZipURL = renPyGameZipURL?.standardizedFileURL.resolvingSymlinksInPath()
        self.godotRuntimeDir = godotRuntimeDir?.standardizedFileURL.resolvingSymlinksInPath()
        self.godotPackInfo = godotPackInfo
        self.ruffleRuntimeDir = ruffleRuntimeDir?.standardizedFileURL.resolvingSymlinksInPath()
        self.ruffleSWFFile = ruffleSWFFile
        self.preferredPort = preferredPort
        self.crossOriginIsolated = crossOriginIsolated
        self.sessionToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        self.onMissingTexts = onMissingTexts

        if let asarURL = asarArchiveURL?.standardizedFileURL.resolvingSymlinksInPath(),
           let parsed = try? AsarArchive.inspect(at: asarURL) {
            self.asarArchiveURL = asarURL
            self.asarArchive = parsed
            self.asarUnpackedRoot = URL(fileURLWithPath: asarURL.path + ".unpacked", isDirectory: true)
                .standardizedFileURL.resolvingSymlinksInPath()
            var lowerMap: [String: AsarEntry] = [:]
            lowerMap.reserveCapacity(parsed.entries.count)
            for entry in parsed.entries where !entry.isDirectory && !entry.isSymlink {
                let key = entry.path.lowercased()
                if lowerMap[key] == nil {
                    lowerMap[key] = entry
                }
            }
            self.asarLowerIndex = lowerMap
        } else {
            self.asarArchiveURL = nil
            self.asarArchive = nil
            self.asarUnpackedRoot = nil
            self.asarLowerIndex = [:]
        }
    }

    func start() async throws -> UInt16 {
        if let preferredPort, let nwPort = NWEndpoint.Port(rawValue: preferredPort) {
            if let bound = try? await startListener(on: nwPort) {
                return bound
            }
        }
        return try await startListener(on: .any)
    }

    private func startListener(on endpointPort: NWEndpoint.Port) async throws -> UInt16 {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: endpointPort)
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

        // Ren'Py WebAssembly 宿主与 game.zip 路由
        if path.hasPrefix("/__tsumigeya__/renpy/") {
            handleRenPyRoute(path: path, headOnly: method == "HEAD", rangeHeader: headers["range"], on: connection)
            return
        }

        // Godot WebAssembly 宿主与 .pck 零拷贝切片路由
        if path.hasPrefix("/__tsumigeya__/godot/") {
            handleGodotRoute(path: path, headOnly: method == "HEAD", rangeHeader: headers["range"], on: connection)
            return
        }

        // Ruffle Flash WebAssembly 宿主与 .swf 路由
        if path.hasPrefix("/__tsumigeya__/ruffle/") {
            handleRuffleRoute(path: path, headOnly: method == "HEAD", rangeHeader: headers["range"], on: connection)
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

        if path == "/__tsumigeya__/wasm-save/list" && method == "GET" {
            let entries = listNestedSaveEntries()
            let json = (try? JSONSerialization.data(withJSONObject: entries)) ?? Data("[]".utf8)
            sendResponse(status: "200 OK", contentType: "application/json; charset=utf-8", body: json, on: connection)
            return
        }

        if path.hasPrefix("/__tsumigeya__/wasm-save/file/") {
            let rawRel = String(path.dropFirst("/__tsumigeya__/wasm-save/file/".count))
            let decodedRel = rawRel.removingPercentEncoding ?? rawRel
            guard Self.isSafeNestedSavePath(decodedRel) else {
                sendResponse(status: "400 Bad Request", contentType: "text/plain", body: Data("Invalid path".utf8), on: connection)
                return
            }
            let rootPath = saveDirectory.standardizedFileURL.resolvingSymlinksInPath().path
            let target = saveDirectory.appendingPathComponent(decodedRel).standardizedFileURL
            let resolvedParent = target.deletingLastPathComponent().resolvingSymlinksInPath().path
            guard resolvedParent == rootPath || resolvedParent.hasPrefix(rootPath + "/") || !FileManager.default.fileExists(atPath: target.deletingLastPathComponent().path) else {
                sendResponse(status: "403 Forbidden", contentType: "text/plain", body: Data("Forbidden".utf8), on: connection)
                return
            }

            switch method {
            case "GET":
                if let data = try? Data(contentsOf: target) {
                    sendResponse(status: "200 OK", contentType: "application/octet-stream", body: data, on: connection)
                } else {
                    sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
                }
            case "PUT", "POST":
                do {
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let finalParent = target.deletingLastPathComponent().resolvingSymlinksInPath().path
                    guard finalParent == rootPath || finalParent.hasPrefix(rootPath + "/") else {
                        sendResponse(status: "403 Forbidden", contentType: "text/plain", body: Data("Forbidden".utf8), on: connection)
                        return
                    }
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

    private func handleGodotRoute(path: String, headOnly: Bool, rangeHeader: String?, on connection: NWConnection) {
        let rawSuffix = String(path.dropFirst("/__tsumigeya__/godot/".count))
        let decoded = rawSuffix.removingPercentEncoding ?? rawSuffix
        let targetRel = decoded.isEmpty ? "index.html" : decoded

        if targetRel == "index.html" {
            let wasmSize: Int
            if let runtimeDir = godotRuntimeDir {
                let wasmURL = runtimeDir.appendingPathComponent("godot.wasm")
                wasmSize = (try? wasmURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            } else {
                wasmSize = 0
            }
            let pckSize = godotPackInfo?.length ?? 0
            let html = Self.buildGodotShellHTML(wasmSize: wasmSize, pckSize: pckSize)
            let data = Data(html.utf8)
            sendResponse(
                status: "200 OK",
                contentType: "text/html; charset=utf-8",
                body: headOnly ? Data() : data,
                declaredLength: data.count,
                extraHeaders: ["Cache-Control: no-store"],
                on: connection)
            return
        }

        if targetRel == "game.pck" {
            guard let pack = godotPackInfo else {
                sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
                return
            }
            serveByteRange(
                from: pack.fileURL,
                baseOffset: pack.offset,
                totalLength: pack.length,
                mime: "application/octet-stream",
                contentEncoding: nil,
                headOnly: headOnly,
                rangeHeader: rangeHeader,
                on: connection)
            return
        }

        guard let runtimeDir = godotRuntimeDir else {
            sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
            return
        }
        let fileURL = runtimeDir.appendingPathComponent(targetRel).standardizedFileURL.resolvingSymlinksInPath()
        guard fileURL.path == runtimeDir.path || fileURL.path.hasPrefix(runtimeDir.path + "/") else {
            sendResponse(status: "403 Forbidden", contentType: "text/plain", body: Data(), on: connection)
            return
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue else {
            sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
            return
        }
        let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let meta = Self.resolveContentMeta(for: fileURL.lastPathComponent)
        serveByteRange(
            from: fileURL,
            baseOffset: 0,
            totalLength: size,
            mime: meta.mime,
            contentEncoding: meta.contentEncoding,
            headOnly: headOnly,
            rangeHeader: rangeHeader,
            on: connection)
    }

    private static func buildGodotShellHTML(wasmSize: Int, pckSize: Int) -> String {
        """
        <!DOCTYPE html>
        <html lang="zh-Hans">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no, viewport-fit=cover">
        <title>Godot Player</title>
        <style>
          html, body {
            margin: 0; padding: 0; width: 100%; height: 100%;
            background: #000; overflow: hidden; touch-action: none;
            display: flex; align-items: center; justify-content: center;
          }
          #canvas { display: block; width: 100%; height: 100%; outline: none; }
          #status {
            position: fixed; top: 50%; left: 50%; transform: translate(-50%, -50%);
            color: #fff; font: 14px -apple-system, sans-serif; text-align: center;
            background: rgba(0,0,0,0.72); padding: 12px 18px; border-radius: 12px;
            max-width: 82%; word-break: break-word;
          }
        </style>
        </head>
        <body>
        <canvas id="canvas" tabindex="-1"></canvas>
        <div id="status">Loading Godot…</div>
        <script src="/__tsumigeya__/godot/godot.js"></script>
        <script>
          (function () {
            var statusEl = document.getElementById('status');
            var canvas = document.getElementById('canvas');
            if (typeof Engine !== 'function') {
              statusEl.textContent = 'Godot Web runtime failed to load.';
              return;
            }
            var config = {
              executable: '/__tsumigeya__/godot/godot',
              mainPack: '/__tsumigeya__/godot/game.pck',
              fileSizes: {
                '/__tsumigeya__/godot/godot.wasm': \(wasmSize),
                '/__tsumigeya__/godot/game.pck': \(pckSize)
              },
              canvasResizePolicy: 2,
              focusCanvas: true,
              experimentalVK: false
            };
            var engine = new Engine(config);
            engine.startGame({
              canvas: canvas,
              mainPack: '/__tsumigeya__/godot/game.pck',
              onProgress: function (current, total) {
                if (total > 0) {
                  var pct = Math.min(100, Math.round((current / total) * 100));
                  statusEl.textContent = 'Loading Godot… ' + pct + '%';
                }
              }
            }).then(function () {
              statusEl.style.display = 'none';
              canvas.focus();
            }).catch(function (err) {
              statusEl.textContent = 'Godot error: ' + (err && err.message ? err.message : String(err));
            });
          })();
        </script>
        </body>
        </html>
        """
    }

    private func handleRuffleRoute(path: String, headOnly: Bool, rangeHeader: String?, on connection: NWConnection) {
        let rawSuffix = String(path.dropFirst("/__tsumigeya__/ruffle/".count))
        let decoded = rawSuffix.removingPercentEncoding ?? rawSuffix
        let targetRel = decoded.isEmpty ? "index.html" : decoded

        if targetRel == "index.html" {
            let html = """
            <!DOCTYPE html>
            <html lang="en">
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
            <title>Ruffle</title>
            <style>
              html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #000; overflow: hidden; }
              #container { width: 100%; height: 100%; display: flex; align-items: center; justify-content: center; }
              ruffle-player { width: 100%; height: 100%; }
            </style>
            </head>
            <body>
            <div id="container"></div>
            <script src="/__tsumigeya__/ruffle/ruffle.js"></script>
            <script>
              window.RufflePlayer = window.RufflePlayer || {};
              window.RufflePlayer.config = {
                publicPath: '/__tsumigeya__/ruffle/',
                autoplay: 'on',
                unmuteOverlay: 'hidden',
                letterbox: 'on',
                contextMenu: 'off'
              };
              window.addEventListener('DOMContentLoaded', function () {
                var ruffle = window.RufflePlayer.newest();
                var player = ruffle.createPlayer();
                document.getElementById('container').appendChild(player);
                player.load('/__tsumigeya__/ruffle/game.swf');
              });
            </script>
            </body>
            </html>
            """
            sendResponse(status: "200 OK", contentType: "text/html; charset=utf-8", body: headOnly ? Data() : Data(html.utf8), on: connection)
            return
        }

        if targetRel == "game.swf", let swfFile = ruffleSWFFile {
            let swfURL = contentRoot.appendingPathComponent(swfFile).standardizedFileURL.resolvingSymlinksInPath()
            let rootPath = contentRoot.path
            guard swfURL.path == rootPath || swfURL.path.hasPrefix(rootPath + "/"),
                  FileManager.default.fileExists(atPath: swfURL.path) else {
                sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
                return
            }
            let size = (try? swfURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            serveByteRange(
                from: swfURL,
                baseOffset: 0,
                totalLength: size,
                mime: "application/x-shockwave-flash",
                contentEncoding: nil,
                headOnly: headOnly,
                rangeHeader: rangeHeader,
                on: connection)
            return
        }

        guard let runtimeDir = ruffleRuntimeDir else {
            sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
            return
        }
        let fileURL = runtimeDir.appendingPathComponent(targetRel).standardizedFileURL.resolvingSymlinksInPath()
        guard fileURL.path == runtimeDir.path || fileURL.path.hasPrefix(runtimeDir.path + "/") else {
            sendResponse(status: "403 Forbidden", contentType: "text/plain", body: Data(), on: connection)
            return
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue else {
            sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
            return
        }
        let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let meta = Self.resolveContentMeta(for: fileURL.lastPathComponent)
        serveByteRange(
            from: fileURL,
            baseOffset: 0,
            totalLength: size,
            mime: meta.mime,
            contentEncoding: meta.contentEncoding,
            headOnly: headOnly,
            rangeHeader: rangeHeader,
            on: connection)
    }

    private func handleRenPyRoute(path: String, headOnly: Bool, rangeHeader: String?, on connection: NWConnection) {
        let rawSuffix = String(path.dropFirst("/__tsumigeya__/renpy/".count))
        let decoded = rawSuffix.removingPercentEncoding ?? rawSuffix
        let targetRel = decoded.isEmpty ? "index.html" : decoded

        if targetRel == "game.zip" || targetRel == "game.data" {
            guard let zipURL = renPyGameZipURL,
                  FileManager.default.fileExists(atPath: zipURL.path) else {
                sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
                return
            }
            let size = (try? zipURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            serveByteRange(
                from: zipURL,
                baseOffset: 0,
                totalLength: size,
                mime: "application/zip",
                contentEncoding: nil,
                headOnly: headOnly,
                rangeHeader: rangeHeader,
                on: connection)
            return
        }

        if targetRel.hasPrefix("game/") {
            serveStaticFile(path: "/\(targetRel)", headOnly: headOnly, rangeHeader: rangeHeader, on: connection)
            return
        }

        guard let runtimeDir = renPyRuntimeDir else {
            sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
            return
        }
        let fileURL = runtimeDir.appendingPathComponent(targetRel).standardizedFileURL.resolvingSymlinksInPath()
        guard fileURL.path == runtimeDir.path || fileURL.path.hasPrefix(runtimeDir.path + "/") else {
            sendResponse(status: "403 Forbidden", contentType: "text/plain", body: Data(), on: connection)
            return
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue else {
            sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
            return
        }
        let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let meta = Self.resolveContentMeta(for: fileURL.lastPathComponent)
        serveByteRange(
            from: fileURL,
            baseOffset: 0,
            totalLength: size,
            mime: meta.mime,
            contentEncoding: meta.contentEncoding,
            headOnly: headOnly,
            rangeHeader: rangeHeader,
            on: connection)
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
        if FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue {
            let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let meta = Self.resolveContentMeta(for: fileURL.lastPathComponent)
            serveByteRange(
                from: fileURL,
                baseOffset: 0,
                totalLength: size,
                mime: meta.mime,
                contentEncoding: meta.contentEncoding,
                headOnly: headOnly,
                rangeHeader: rangeHeader,
                on: connection)
            return
        }

        if let asarArchive, let asarArchiveURL {
            if let entry = asarArchive.entry(for: targetRel) ?? asarLowerIndex[targetRel.lowercased()],
               !entry.isDirectory, !entry.isSymlink {
                let filename = (entry.path as NSString).lastPathComponent
                let meta = Self.resolveContentMeta(for: filename)

                if entry.isUnpacked, let unpackedRoot = asarUnpackedRoot {
                    let unpackedURL = unpackedRoot.appendingPathComponent(entry.path).standardizedFileURL.resolvingSymlinksInPath()
                    if unpackedURL.path.hasPrefix(unpackedRoot.path + "/"),
                       FileManager.default.fileExists(atPath: unpackedURL.path, isDirectory: &isDir),
                       !isDir.boolValue {
                        let size = (try? unpackedURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                        serveByteRange(
                            from: unpackedURL,
                            baseOffset: 0,
                            totalLength: size,
                            mime: meta.mime,
                            contentEncoding: meta.contentEncoding,
                            headOnly: headOnly,
                            rangeHeader: rangeHeader,
                            on: connection)
                        return
                    }
                } else {
                    serveByteRange(
                        from: asarArchiveURL,
                        baseOffset: UInt64(asarArchive.dataOffset + entry.offset),
                        totalLength: entry.size,
                        mime: meta.mime,
                        contentEncoding: meta.contentEncoding,
                        headOnly: headOnly,
                        rangeHeader: rangeHeader,
                        on: connection)
                    return
                }
            }
        }

        sendResponse(status: "404 Not Found", contentType: "text/plain", body: Data(), on: connection)
    }

    private func serveByteRange(
        from fileURL: URL,
        baseOffset: UInt64,
        totalLength: Int,
        mime: String,
        contentEncoding: String?,
        headOnly: Bool,
        rangeHeader: String?,
        on connection: NWConnection
    ) {
        var extraHeaders = ["Accept-Ranges: bytes", "Cache-Control: no-store"]
        if let contentEncoding {
            extraHeaders.append("Content-Encoding: \(contentEncoding)")
        }

        let status: String
        let startByte: Int
        let sendLength: Int

        if let rangeHeader {
            guard let slice = parseByteRange(rangeHeader, total: totalLength) else {
                sendResponse(
                    status: "416 Range Not Satisfiable",
                    contentType: "text/plain",
                    body: Data(),
                    extraHeaders: ["Content-Range: bytes */\(totalLength)"],
                    on: connection)
                return
            }
            status = "206 Partial Content"
            startByte = slice.lowerBound
            sendLength = slice.upperBound - slice.lowerBound + 1
            extraHeaders.append("Content-Range: bytes \(slice.lowerBound)-\(slice.upperBound)/\(totalLength)")
        } else {
            status = "200 OK"
            startByte = 0
            sendLength = totalLength
        }

        if headOnly || sendLength <= 0 {
            sendResponse(
                status: status,
                contentType: mime,
                body: Data(),
                declaredLength: max(0, sendLength),
                extraHeaders: extraHeaders,
                on: connection)
            return
        }

        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            sendResponse(status: "500 Internal Server Error", contentType: "text/plain", body: Data(), on: connection)
            return
        }

        let fileStart = baseOffset + UInt64(startByte)
        do {
            try handle.seek(toOffset: fileStart)
        } catch {
            try? handle.close()
            sendResponse(status: "500 Internal Server Error", contentType: "text/plain", body: Data(), on: connection)
            return
        }

        if sendLength <= Self.streamingThreshold {
            defer { try? handle.close() }
            guard let body = try? handle.read(upToCount: sendLength) else {
                sendResponse(status: "500 Internal Server Error", contentType: "text/plain", body: Data(), on: connection)
                return
            }
            sendResponse(
                status: status,
                contentType: mime,
                body: body,
                declaredLength: body.count,
                extraHeaders: extraHeaders,
                on: connection)
            return
        }

        let headerData = buildHeaderData(
            status: status,
            contentType: mime,
            contentLength: sendLength,
            extraHeaders: extraHeaders)
        let sender = StreamSender(
            handle: handle,
            remaining: sendLength,
            chunkSize: Self.streamingChunkSize,
            connection: connection,
            queue: queue)
        sender.start(headerData: headerData)
    }

    private final class StreamSender: @unchecked Sendable {
        private let handle: FileHandle
        private var remaining: Int
        private let chunkSize: Int
        private let connection: NWConnection
        private let queue: DispatchQueue

        init(handle: FileHandle, remaining: Int, chunkSize: Int, connection: NWConnection, queue: DispatchQueue) {
            self.handle = handle
            self.remaining = remaining
            self.chunkSize = chunkSize
            self.connection = connection
            self.queue = queue
        }

        func start(headerData: Data) {
            connection.send(content: headerData, completion: .contentProcessed { [self] error in
                if error != nil {
                    self.finish()
                    return
                }
                self.queue.async { self.sendNext() }
            })
        }

        private func sendNext() {
            guard remaining > 0 else {
                finish()
                return
            }
            let toRead = min(chunkSize, remaining)
            guard let chunk = try? handle.read(upToCount: toRead), !chunk.isEmpty else {
                finish()
                return
            }
            remaining -= chunk.count
            connection.send(content: chunk, completion: .contentProcessed { [self] error in
                if error != nil || self.remaining <= 0 {
                    self.finish()
                    return
                }
                self.queue.async { self.sendNext() }
            })
        }

        private func finish() {
            try? handle.close()
            connection.cancel()
        }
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

    private func buildHeaderData(
        status: String,
        contentType: String,
        contentLength: Int,
        extraHeaders: [String]
    ) -> Data {
        var headerLines = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(contentLength)",
            "Connection: close",
        ]
        if crossOriginIsolated {
            headerLines.append("Cross-Origin-Opener-Policy: same-origin")
            headerLines.append("Cross-Origin-Embedder-Policy: require-corp")
        }
        headerLines.append(contentsOf: extraHeaders)
        return Data((headerLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    private func sendResponse(
        status: String,
        contentType: String,
        body: Data,
        declaredLength: Int? = nil,
        extraHeaders: [String] = [],
        on connection: NWConnection
    ) {
        var payload = buildHeaderData(
            status: status,
            contentType: contentType,
            contentLength: declaredLength ?? body.count,
            extraHeaders: extraHeaders)
        payload.append(body)

        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func listNestedSaveEntries() -> [[String: Any]] {
        let fm = FileManager.default
        let rootURL = saveDirectory.standardizedFileURL.resolvingSymlinksInPath()
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        let prefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        var result: [[String: Any]] = []
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  values.isSymbolicLink != true else { continue }
            let fullPath = fileURL.standardizedFileURL.resolvingSymlinksInPath().path
            guard fullPath.hasPrefix(prefix) else { continue }
            let rel = String(fullPath.dropFirst(prefix.count))
            guard Self.isSafeNestedSavePath(rel) else { continue }
            result.append([
                "path": rel,
                "mtime": Int((values.contentModificationDate ?? Date(timeIntervalSince1970: 0)).timeIntervalSince1970),
                "size": values.fileSize ?? 0
            ])
        }
        return result.sorted { ($0["path"] as? String ?? "") < ($1["path"] as? String ?? "") }
    }

    private static func isSafeNestedSavePath(_ rel: String) -> Bool {
        guard (try? Extract.assertSafeEntry(rel)) != nil else { return false }
        let segments = rel.split(separator: "/")
        guard !segments.isEmpty else { return false }
        for seg in segments {
            if seg.hasPrefix(".") || seg.hasSuffix(".tsumigeya-bak") { return false }
        }
        return true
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

    static func resolveContentMeta(for filename: String) -> (mime: String, contentEncoding: String?) {
        let lower = filename.lowercased()
        if lower.hasSuffix(".br") {
            let inner = String(lower.dropLast(3))
            let ext = (inner as NSString).pathExtension
            return (mimeType(for: ext), "br")
        }
        if lower.hasSuffix(".gz") {
            let inner = String(lower.dropLast(3))
            let ext = (inner as NSString).pathExtension
            return (mimeType(for: ext), "gzip")
        }
        return (mimeType(for: (lower as NSString).pathExtension), nil)
    }

    private static func mimeType(for ext: String) -> String {
        switch ext {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs", "cjs": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "wasm": return "application/wasm"
        case "pck", "data": return "application/octet-stream"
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
