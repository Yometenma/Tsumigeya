// Unity 游戏 BepInEx + XUnity.AutoTranslator 一键部署与本地翻译桥接服务。
// 仅监听本机回环 127.0.0.1，兼容 XUnity 的 CustomTranslate 协议，复用 Tsumigeya 现有翻译与术语表。
import Foundation
import Network
import Synchronization

public enum UnityArch: String, Sendable, Equatable {
    case x64
    case x86
}

public enum XUnityDeployError: Error, LocalizedError, Sendable {
    case notUnityGame
    case downloadFailed(String)
    case extractFailed(String)
    case ioFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notUnityGame:
            return L10n.string("未在目录中检测到 Unity 游戏特征（缺少 UnityPlayer.dll 或 *_Data 目录）。")
        case .downloadFailed(let detail):
            return String(format: L10n.string("下载 BepInEx / XUnity 组件失败：%@"), detail)
        case .extractFailed(let detail):
            return String(format: L10n.string("解压 BepInEx / XUnity 组件失败：%@"), detail)
        case .ioFailed(let detail):
            return String(format: L10n.string("写入 XUnity 配置失败：%@"), detail)
        }
    }
}

public enum XUnityDeployer {
    public static let bepInExVersion = "5.4.23.2"
    public static let xunityVersion = "5.4.5"

    public static func bepInExURL(arch: UnityArch) -> URL {
        let archSuffix = arch == .x64 ? "win_x64" : "win_x86"
        return URL(string: "https://github.com/BepInEx/BepInEx/releases/download/v\(bepInExVersion)/BepInEx_\(archSuffix)_\(bepInExVersion).zip")!
    }

    public static let xunityURL = URL(
        string: "https://github.com/bbepis/XUnity.AutoTranslator/releases/download/v\(xunityVersion)/XUnity.AutoTranslator-BepInEx-\(xunityVersion).zip"
    )!

    /// 判断目录是否为 Unity 游戏目录。
    public static func isUnityGameDirectory(_ folder: String, fileManager: FileManager = .default) -> Bool {
        let root = URL(fileURLWithPath: folder)
        if fileManager.fileExists(atPath: root.appendingPathComponent("UnityPlayer.dll").path) {
            return true
        }
        let entries = (try? fileManager.contentsOfDirectory(atPath: folder)) ?? []
        return entries.contains { name in
            guard name.hasSuffix("_Data") else { return false }
            let managed = root.appendingPathComponent(name).appendingPathComponent("Managed").path
            let globalMetadata = root.appendingPathComponent(name).appendingPathComponent("il2cpp_data").path
            return fileManager.fileExists(atPath: managed) || fileManager.fileExists(atPath: globalMetadata)
        }
    }

    /// 检查游戏目录是否已部署 BepInEx + XUnity.AutoTranslator。
    public static func isDeployed(in folder: String, fileManager: FileManager = .default) -> Bool {
        let root = URL(fileURLWithPath: folder)
        let doorstop = root.appendingPathComponent("winhttp.dll").path
        let plugin = root.appendingPathComponent("BepInEx/plugins/XUnity.AutoTranslator/XUnity.AutoTranslator.Plugin.Core.dll").path
        return fileManager.fileExists(atPath: doorstop) && fileManager.fileExists(atPath: plugin)
    }

    /// 通过 PE 头 Machine 字段探测 Unity 游戏是 x64 还是 x86（默认回落 x64）。
    public static func detectArchitecture(in folder: String, exePath: String? = nil, fileManager: FileManager = .default) -> UnityArch {
        let candidates: [String] = [
            (folder as NSString).appendingPathComponent("UnityPlayer.dll"),
            exePath ?? ""
        ].filter { !$0.isEmpty && fileManager.fileExists(atPath: $0) }

        for path in candidates {
            if let arch = inspectPEMachine(atPath: path) {
                return arch
            }
        }
        return .x64
    }

    public static func inspectPEMachine(atPath path: String) -> UnityArch? {
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else { return nil }
        defer { try? handle.close() }
        guard let dos = try? handle.read(upToCount: 64), dos.count == 64,
              dos[0] == 0x4D, dos[1] == 0x5A else { return nil }
        let peOffset = UInt32(dos[60])
            | (UInt32(dos[61]) << 8)
            | (UInt32(dos[62]) << 16)
            | (UInt32(dos[63]) << 24)
        guard (try? handle.seek(toOffset: UInt64(peOffset))) != nil,
              let peHeader = try? handle.read(upToCount: 6), peHeader.count == 6,
              peHeader[0] == 0x50, peHeader[1] == 0x45, peHeader[2] == 0, peHeader[3] == 0 else {
            return nil
        }
        let machine = UInt16(peHeader[4]) | (UInt16(peHeader[5]) << 8)
        switch machine {
        case 0x8664, 0xAA64: return .x64
        case 0x014C: return .x86
        default: return nil
        }
    }

    /// 写入或更新 `BepInEx/config/AutoTranslatorConfig.ini`，将翻译端点指向 Tsumigeya 本地桥接服务。
    @discardableResult
    public static func writeConfig(
        in folder: String,
        bridgePort: UInt16,
        targetLanguage: String = "zh-CN",
        sourceLanguage: String = "ja",
        fileManager: FileManager = .default
    ) throws -> URL {
        let configDir = URL(fileURLWithPath: folder, isDirectory: true)
            .appendingPathComponent("BepInEx/config", isDirectory: true)
        let configURL = configDir.appendingPathComponent("AutoTranslatorConfig.ini")
        do {
            try fileManager.createDirectory(at: configDir, withIntermediateDirectories: true)
            let content = """
            [Service]
            Endpoint=CustomTranslate

            [General]
            Language=\(targetLanguage)
            FromLanguage=\(sourceLanguage)

            [Custom]
            Url=http://127.0.0.1:\(bridgePort)/translate

            [Behaviour]
            MaxCharactersPerTranslation=500
            IgnoreWhitespaceInDialogue=True
            EnableTranslationScoping=True
            EnableBatching=False
            """
            try Data(content.utf8).write(to: configURL, options: .atomic)
            return configURL
        } catch {
            throw XUnityDeployError.ioFailed(error.localizedDescription)
        }
    }

    /// 下载并部署 BepInEx + XUnity.AutoTranslator 到 Unity 游戏目录（复用 `<dataDir>/cache/xunity/` 缓存）。
    public static func deploy(
        to folder: String,
        exePath: String? = nil,
        dataDir: String,
        bridgePort: UInt16,
        targetLanguage: String = "zh-CN",
        fileManager: FileManager = .default
    ) async throws {
        guard isUnityGameDirectory(folder, fileManager: fileManager) else {
            throw XUnityDeployError.notUnityGame
        }
        let arch = detectArchitecture(in: folder, exePath: exePath, fileManager: fileManager)
        let cacheDir = URL(fileURLWithPath: dataDir, isDirectory: true)
            .appendingPathComponent("cache/xunity", isDirectory: true)
        try fileManager.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        let bepZip = cacheDir.appendingPathComponent("BepInEx_\(arch.rawValue)_\(bepInExVersion).zip")
        let xunityZip = cacheDir.appendingPathComponent("XUnity_\(xunityVersion).zip")

        try await ensureDownloaded(url: bepInExURL(arch: arch), to: bepZip, fileManager: fileManager)
        try await ensureDownloaded(url: xunityURL, to: xunityZip, fileManager: fileManager)

        if let err = ZipReader.extract(archive: bepZip.path, to: folder, fileManager: fileManager) {
            throw XUnityDeployError.extractFailed(err)
        }
        if let err = ZipReader.extract(archive: xunityZip.path, to: folder, fileManager: fileManager) {
            throw XUnityDeployError.extractFailed(err)
        }
        _ = try writeConfig(in: folder, bridgePort: bridgePort, targetLanguage: targetLanguage, fileManager: fileManager)
    }

    private static func ensureDownloaded(url: URL, to destination: URL, fileManager: FileManager) async throws {
        if fileManager.fileExists(atPath: destination.path) { return }
        let (tempURL, response) = try await URLSession.shared.download(from: url)
        defer { try? fileManager.removeItem(at: tempURL) }
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw XUnityDeployError.downloadFailed("HTTP \(code)")
        }
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: tempURL, to: destination)
    }
}

// MARK: - 本地 CustomTranslate 转发桥（仅监听 127.0.0.1）

public final class XUnityBridgeServer: @unchecked Sendable {
    private let translator: @Sendable (String) async throws -> String
    private let cache = Mutex<[String: String]>([:])
    private let queue = DispatchQueue(label: "com.yomex.tsumigeya.xunity.bridge", qos: .userInitiated)
    private var listener: NWListener?
    public private(set) var port: UInt16 = 0

    public init(translator: @escaping @Sendable (String) async throws -> String) {
        self.translator = translator
    }

    public func start(preferredPort: UInt16? = nil) async throws -> UInt16 {
        let params = NWParameters.tcp
        let endpointPort: NWEndpoint.Port = preferredPort.flatMap(NWEndpoint.Port.init(rawValue:)) ?? .any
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
            if error != nil { connection.cancel(); return }
            var accumulated = buffer
            if let data { accumulated.append(data) }
            let delimiter = Data([0x0D, 0x0A, 0x0D, 0x0A])
            if let range = accumulated.range(of: delimiter) {
                let headerData = Data(accumulated[..<range.lowerBound])
                self.processRequest(headerData: headerData, connection: connection)
                return
            }
            if isComplete || accumulated.count > 256 * 1024 {
                connection.cancel()
            } else {
                self.receiveRequest(on: connection, buffer: accumulated)
            }
        }
    }

    private func processRequest(headerData: Data, connection: NWConnection) {
        guard let headerText = String(data: headerData, encoding: .utf8),
              let requestLine = headerText.components(separatedBy: "\r\n").first else {
            sendText(status: "400 Bad Request", body: "", on: connection)
            return
        }
        let tokens = requestLine.split(separator: " ")
        guard tokens.count >= 2 else {
            sendText(status: "400 Bad Request", body: "", on: connection)
            return
        }
        let rawTarget = String(tokens[1])
        guard let components = URLComponents(string: "http://127.0.0.1\(rawTarget)"),
              components.path == "/translate" else {
            sendText(status: "404 Not Found", body: "", on: connection)
            return
        }
        let sourceText = (components.queryItems?.first(where: { $0.name == "text" })?.value ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sourceText.isEmpty else {
            sendText(status: "200 OK", body: "", on: connection)
            return
        }

        if let cached = cache.withLock({ $0[sourceText] }) {
            sendText(status: "200 OK", body: cached, on: connection)
            return
        }

        let translator = self.translator
        Task { [weak self] in
            guard let self else { connection.cancel(); return }
            do {
                let translated = try await translator(sourceText)
                self.cache.withLock { dict in
                    if dict.count > 10_000 { dict.removeAll(keepingCapacity: true) }
                    dict[sourceText] = translated
                }
                self.sendText(status: "200 OK", body: translated, on: connection)
            } catch {
                self.sendText(status: "502 Bad Gateway", body: sourceText, on: connection)
            }
        }
    }

    private func sendText(status: String, body: String, on connection: NWConnection) {
        let data = Data(body.utf8)
        var packet = Data((
            "HTTP/1.1 \(status)\r\n" +
            "Content-Type: text/plain; charset=utf-8\r\n" +
            "Content-Length: \(data.count)\r\n" +
            "Connection: close\r\n\r\n"
        ).utf8)
        packet.append(data)
        connection.send(content: packet, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
