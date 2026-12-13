import Foundation
import CryptoKit

// MARK: - Wine 内存修改器数据模型与通信协议

public enum WineMemoryValueType: String, Codable, CaseIterable, Sendable, Identifiable {
    case i8, u8, i16, u16, i32, u32, i64, u64, f32, f64, utf8, utf16, aob

    public var id: String { rawValue }

    public var isNumeric: Bool {
        switch self {
        case .i8, .u8, .i16, .u16, .i32, .u32, .i64, .u64, .f32, .f64:
            return true
        case .utf8, .utf16, .aob:
            return false
        }
    }

    public var supportsHexInput: Bool {
        switch self {
        case .i8, .u8, .i16, .u16, .i32, .u32, .i64, .u64:
            return true
        default:
            return false
        }
    }

    public var displayName: String {
        switch self {
        case .i32: return L10n.string("4 字节整数 (Int32)")
        case .i16: return L10n.string("2 字节整数 (Int16)")
        case .i8: return L10n.string("1 字节整数 (Int8)")
        case .i64: return L10n.string("8 字节整数 (Int64)")
        case .u32: return L10n.string("无符号 4 字节 (UInt32)")
        case .u16: return L10n.string("无符号 2 字节 (UInt16)")
        case .u8: return L10n.string("无符号 1 字节 (UInt8)")
        case .u64: return L10n.string("无符号 8 字节 (UInt64)")
        case .f32: return L10n.string("单精度浮点 (Float)")
        case .f64: return L10n.string("双精度浮点 (Double)")
        case .utf8: return L10n.string("文本 (UTF-8)")
        case .utf16: return L10n.string("文本 (UTF-16)")
        case .aob: return L10n.string("字节数组 (AOB)")
        }
    }

    public var shortLabel: String {
        switch self {
        case .i8: return "Int8"
        case .u8: return "UInt8"
        case .i16: return "Int16"
        case .u16: return "UInt16"
        case .i32: return "Int32"
        case .u32: return "UInt32"
        case .i64: return "Int64"
        case .u64: return "UInt64"
        case .f32: return "Float"
        case .f64: return "Double"
        case .utf8: return "UTF-8"
        case .utf16: return "UTF-16"
        case .aob: return "AOB"
        }
    }

    public static var orderedForUI: [WineMemoryValueType] {
        [.i32, .f32, .f64, .i16, .i64, .i8, .u32, .u16, .u8, .u64, .utf8, .utf16, .aob]
    }
}

public enum WineMemoryCompareMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case exact
    case greater
    case less
    case between
    case unknown
    case increased
    case increasedBy
    case decreased
    case decreasedBy
    case changed
    case unchanged

    public var id: String { rawValue }

    public var needsSingleValue: Bool {
        switch self {
        case .exact, .greater, .less, .increasedBy, .decreasedBy:
            return true
        default:
            return false
        }
    }

    public var needsRange: Bool { self == .between }

    public static func firstScanOptions(for type: WineMemoryValueType) -> [WineMemoryCompareMode] {
        if type.isNumeric {
            return [.exact, .greater, .less, .between, .unknown]
        }
        return [.exact]
    }

    public static var nextScanOptions: [WineMemoryCompareMode] {
        [.exact, .increased, .increasedBy, .decreased, .decreasedBy, .changed, .unchanged, .greater, .less, .between]
    }
}

public struct WineMemoryProcess: Codable, Sendable, Equatable, Identifiable {
    public let pid: UInt32
    public let name: String
    public let path: String?
    public let is32Bit: Bool
    public let isSystem: Bool

    public var id: UInt32 { pid }

    public init(pid: UInt32, name: String, path: String? = nil, is32Bit: Bool = false, isSystem: Bool = false) {
        self.pid = pid
        self.name = name
        self.path = path
        self.is32Bit = is32Bit
        self.isSystem = isSystem
    }
}

public struct WineMemoryModule: Codable, Sendable, Equatable, Identifiable {
    public let name: String
    public let base: UInt64
    public let size: UInt64

    public var id: UInt64 { base }
}

public struct WineMemoryAttachResult: Codable, Sendable, Equatable {
    public let pid: UInt32
    public let name: String
    public let path: String?
    public let is32Bit: Bool
    public let modules: [WineMemoryModule]
}

public struct WineMemoryHealth: Codable, Sendable, Equatable {
    public let ok: Bool
    public let helperPid: UInt32
    public let attachedPid: UInt32
    public let attachedName: String
    public let frozenCount: Int
}

public struct WineMemoryScanItem: Codable, Sendable, Equatable, Identifiable {
    public let address: String
    public let moduleOffset: String?
    public let value: String
    public let previousValue: String
    public let valueType: WineMemoryValueType

    public var id: String { address }

    public var displayAddress: String {
        if let moduleOffset, !moduleOffset.isEmpty { return moduleOffset }
        return address
    }
}

public struct WineMemoryScanResponse: Codable, Sendable, Equatable {
    public let totalCount: Int
    public let step: Int
    public let canUndo: Bool
    public let isUnknown: Bool
    public let durationMs: Int64?
    public let results: [WineMemoryScanItem]
}

public struct WineMemoryReadResult: Codable, Sendable, Equatable {
    public let id: String
    public let address: String
    public let moduleOffset: String?
    public let value: String
    public let readable: Bool
}

public struct WineMemoryWriteResult: Codable, Sendable, Equatable {
    public let written: Int
    public let failures: [String]?
}

public struct WineMemoryDumpResult: Codable, Sendable, Equatable {
    public let address: String
    public let size: Int
    public let data: String

    public var bytes: Data {
        Data(base64Encoded: data) ?? Data()
    }
}

public struct WineCheatEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var label: String
    public var address: String
    public var moduleOffset: String?
    public var valueType: WineMemoryValueType
    public var value: String
    public var frozen: Bool

    public init(
        id: String = UUID().uuidString,
        label: String,
        address: String,
        moduleOffset: String? = nil,
        valueType: WineMemoryValueType,
        value: String = "",
        frozen: Bool = false
    ) {
        self.id = id
        self.label = label
        self.address = address
        self.moduleOffset = moduleOffset
        self.valueType = valueType
        self.value = value
        self.frozen = frozen
    }

    public var displayAddress: String {
        if let moduleOffset, !moduleOffset.isEmpty { return moduleOffset }
        return address
    }
}

public struct WineCheatTable: Codable, Sendable, Equatable {
    public var schema: Int
    public var gameID: String
    public var entries: [WineCheatEntry]

    public init(schema: Int = 1, gameID: String, entries: [WineCheatEntry] = []) {
        self.schema = schema
        self.gameID = gameID
        self.entries = entries
    }
}

public enum WineMemoryError: LocalizedError, Sendable {
    case helperMissing
    case launchFailed(String)
    case httpError(String)
    case invalidAddress(String)
    case invalidTable(String)

    public var errorDescription: String? {
        switch self {
        case .helperMissing:
            return L10n.string("应用缺少 Windows 内存修改助手组件（tsmg-memhelper.exe）。")
        case .launchFailed(let msg):
            return msg
        case .httpError(let msg):
            return msg
        case .invalidAddress(let msg):
            return msg
        case .invalidTable(let msg):
            return msg
        }
    }
}

// MARK: - 进程自动匹配与静态地址表持久化

public enum WineMemoryProcessMatcher {
    /// 根据游戏配置的主入口 exe 名自动挑选最可能的目标游戏进程。
    public static func preferredProcess(
        in processes: [WineMemoryProcess],
        gamePath: String,
        executableOverride: String? = nil
    ) -> WineMemoryProcess? {
        let nonSystem = processes.filter { !$0.isSystem }
        guard !nonSystem.isEmpty else { return nil }

        var expectedNames: [String] = []
        if let override = executableOverride, !override.isEmpty {
            expectedNames.append((override as NSString).lastPathComponent.lowercased())
        }
        let pathLast = (gamePath as NSString).lastPathComponent.lowercased()
        if pathLast.hasSuffix(".exe") {
            expectedNames.append(pathLast)
        }
        for target in expectedNames {
            if let exact = nonSystem.first(where: { $0.name.lowercased() == target }) {
                return exact
            }
        }
        return nonSystem.first
    }
}

public enum WineCheatTableStore {
    public static func filePath(dataDir: String, gameID: String) -> String {
        let safe = gameID.unicodeScalars.map { scalar -> Character in
            let valid = (scalar >= "a" && scalar <= "z")
                || (scalar >= "A" && scalar <= "Z")
                || (scalar >= "0" && scalar <= "9")
                || scalar == "-" || scalar == "_"
            return valid ? Character(scalar) : "_"
        }
        let stem = safe.isEmpty ? "unknown" : String(safe)
        return (dataDir as NSString)
            .appendingPathComponent("wine-cheat-tables")
            .appending("/\(stem).json")
    }

    public static func load(dataDir: String, gameID: String) throws -> WineCheatTable {
        let path = filePath(dataDir: dataDir, gameID: gameID)
        guard FileManager.default.fileExists(atPath: path) else {
            return WineCheatTable(gameID: gameID)
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return try JSONDecoder().decode(WineCheatTable.self, from: data)
    }

    public static func save(_ table: WineCheatTable, dataDir: String) throws {
        let path = filePath(dataDir: dataDir, gameID: table.gameID)
        let url = URL(fileURLWithPath: path)
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(table)
        try data.write(to: url, options: .atomic)
    }

    public static func remove(dataDir: String, gameID: String) {
        let path = filePath(dataDir: dataDir, gameID: gameID)
        try? FileManager.default.removeItem(atPath: path)
    }

    public static func exportData(_ table: WineCheatTable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(table)
    }

    public static func importData(_ data: Data, gameID: String) throws -> WineCheatTable {
        guard var decoded = try? JSONDecoder().decode(WineCheatTable.self, from: data) else {
            throw WineMemoryError.invalidTable(L10n.string("地址表文件格式无效。"))
        }
        decoded.gameID = gameID
        return decoded
    }
}

// MARK: - 本地 HTTP JSON-RPC 客户端（仅限 127.0.0.1 + Bearer Token）

public final class WineMemoryClient: Sendable {
    public let port: Int
    public let token: String
    private let session: URLSession

    public init(port: Int, token: String) {
        self.port = port
        self.token = token
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 120
        cfg.httpAdditionalHeaders = ["Connection": "close"]
        self.session = URLSession(configuration: cfg)
    }

    private func url(for path: String) -> URL {
        URL(string: "http://127.0.0.1:\(port)\(path)")!
    }

    private struct ErrorPayload: Decodable {
        let error: String
    }

    private func request<Response: Decodable>(
        method: String,
        path: String,
        body: Data? = nil
    ) async throws -> Response {
        var req = URLRequest(url: url(for: path))
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw WineMemoryError.httpError(L10n.string("无法连接 Windows 内存助手。"))
        }
        guard (200..<300).contains(http.statusCode) else {
            if let err = try? JSONDecoder().decode(ErrorPayload.self, from: data) {
                throw WineMemoryError.httpError(err.error)
            }
            throw WineMemoryError.httpError(
                String(format: L10n.string("内存助手返回错误（HTTP %lld）。"), http.statusCode)
            )
        }
        return try JSONDecoder().decode(Response.self, from: data)
    }

    private func postJSON<Body: Encodable, Response: Decodable>(_ path: String, body: Body) async throws -> Response {
        let data = try JSONEncoder().encode(body)
        return try await request(method: "POST", path: path, body: data)
    }

    public func health() async throws -> WineMemoryHealth {
        try await request(method: "GET", path: "/health")
    }

    public func processes() async throws -> [WineMemoryProcess] {
        struct Wrap: Decodable { let processes: [WineMemoryProcess]? }
        let res: Wrap = try await request(method: "GET", path: "/processes")
        return res.processes ?? []
    }

    public func attach(pid: UInt32) async throws -> WineMemoryAttachResult {
        struct Body: Encodable { let pid: UInt32 }
        return try await postJSON("/attach", body: Body(pid: pid))
    }

    public func detach() async throws {
        struct OK: Decodable { let ok: Bool }
        let _: OK = try await request(method: "POST", path: "/detach")
    }

    public func scanFirst(
        valueType: WineMemoryValueType,
        compare: WineMemoryCompareMode,
        value: String,
        value2: String = "",
        hex: Bool = false,
        aligned: Bool = true,
        writableOnly: Bool = true,
        maxResults: Int = 200
    ) async throws -> WineMemoryScanResponse {
        struct Body: Encodable {
            let valueType: WineMemoryValueType
            let compare: WineMemoryCompareMode
            let value: String
            let value2: String
            let hex: Bool
            let aligned: Bool
            let writableOnly: Bool
            let maxResults: Int
        }
        return try await postJSON("/scan/first", body: Body(
            valueType: valueType, compare: compare, value: value, value2: value2,
            hex: hex, aligned: aligned, writableOnly: writableOnly, maxResults: maxResults
        ))
    }

    public func scanNext(
        compare: WineMemoryCompareMode,
        value: String,
        value2: String = "",
        hex: Bool = false,
        maxResults: Int = 200
    ) async throws -> WineMemoryScanResponse {
        struct Body: Encodable {
            let compare: WineMemoryCompareMode
            let value: String
            let value2: String
            let hex: Bool
            let maxResults: Int
        }
        return try await postJSON("/scan/next", body: Body(
            compare: compare, value: value, value2: value2, hex: hex, maxResults: maxResults
        ))
    }

    public func scanUndo() async throws -> WineMemoryScanResponse {
        try await request(method: "POST", path: "/scan/undo")
    }

    public func scanReset() async throws {
        struct OK: Decodable { let ok: Bool }
        let _: OK = try await request(method: "POST", path: "/scan/reset")
    }

    public func scanResults() async throws -> WineMemoryScanResponse {
        try await request(method: "GET", path: "/scan/results")
    }

    public func readMemory(_ entries: [WineCheatEntry]) async throws -> [WineMemoryReadResult] {
        struct Item: Encodable {
            let id: String
            let address: String
            let moduleOffset: String
            let valueType: WineMemoryValueType
            let length: Int
        }
        struct Body: Encodable { let items: [Item] }
        struct Wrap: Decodable { let items: [WineMemoryReadResult]? }
        let payload = entries.map {
            Item(id: $0.id, address: $0.address, moduleOffset: $0.moduleOffset ?? "", valueType: $0.valueType, length: 32)
        }
        let res: Wrap = try await postJSON("/memory/read", body: Body(items: payload))
        return res.items ?? []
    }

    public func writeMemory(
        address: String,
        moduleOffset: String? = nil,
        valueType: WineMemoryValueType,
        value: String,
        hex: Bool = false
    ) async throws -> WineMemoryWriteResult {
        try await writeBatch([(address, moduleOffset, valueType, value, hex)])
    }

    public func writeBatch(
        _ targets: [(address: String, moduleOffset: String?, valueType: WineMemoryValueType, value: String, hex: Bool)]
    ) async throws -> WineMemoryWriteResult {
        struct Item: Encodable {
            let address: String
            let moduleOffset: String
            let valueType: WineMemoryValueType
            let value: String
            let hex: Bool
        }
        struct Body: Encodable { let items: [Item] }
        let payload = targets.map {
            Item(address: $0.address, moduleOffset: $0.moduleOffset ?? "", valueType: $0.valueType, value: $0.value, hex: $0.hex)
        }
        return try await postJSON("/memory/write", body: Body(items: payload))
    }

    public func dumpMemory(address: String, moduleOffset: String? = nil, size: Int = 256) async throws -> WineMemoryDumpResult {
        struct Body: Encodable {
            let address: String
            let moduleOffset: String
            let size: Int
        }
        return try await postJSON("/memory/dump", body: Body(address: address, moduleOffset: moduleOffset ?? "", size: size))
    }

    public func syncFreezes(_ entries: [WineCheatEntry]) async throws -> Int {
        struct Item: Encodable {
            let id: String
            let address: String
            let moduleOffset: String
            let valueType: WineMemoryValueType
            let value: String
        }
        struct Body: Encodable { let items: [Item] }
        struct Wrap: Decodable { let frozenCount: Int }
        let payload = entries.filter(\.frozen).map {
            Item(id: $0.id, address: $0.address, moduleOffset: $0.moduleOffset ?? "", valueType: $0.valueType, value: $0.value)
        }
        let res: Wrap = try await postJSON("/freeze/sync", body: Body(items: payload))
        return res.frozenCount
    }

    public func shutdown() async {
        struct OK: Decodable { let ok: Bool }
        let _: OK? = try? await request(method: "POST", path: "/shutdown")
    }
}

// MARK: - macOS 端 Wine 内存助手启动与生命周期管理

#if os(macOS)
public final class WineMemoryHelperProcess: Sendable {
    public let client: WineMemoryClient
    private let tempDir: URL

    init(client: WineMemoryClient, tempDir: URL) {
        self.client = client
        self.tempDir = tempDir
    }

    public func stop() async {
        await client.shutdown()
        try? FileManager.default.removeItem(at: tempDir)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDir)
    }
}

public enum WineMemoryHelperLauncher {
    public static func helperExecutablePath() -> String? {
        if let packaged = Bundle.main.resourceURL?.appendingPathComponent("Tsumigeya_TsumigeyaCore.bundle"),
           let url = Bundle(url: packaged)?.url(forResource: "tsmg-memhelper", withExtension: "exe", subdirectory: "Wine") {
            return url.path
        }
        return Bundle.module.url(forResource: "tsmg-memhelper", withExtension: "exe", subdirectory: "Wine")?.path
    }

    public static func launch(
        backend: any WineBackend,
        prefix: String,
        options: WineLaunchOptions,
        idleTimeoutSeconds: Int = 45
    ) async throws -> WineMemoryHelperProcess {
        guard let helperPath = helperExecutablePath(),
              FileManager.default.fileExists(atPath: helperPath) else {
            throw WineMemoryError.helperMissing
        }
        guard backend.isAvailable(fileExists: { FileManager.default.fileExists(atPath: $0) }) else {
            throw WineMemoryError.launchFailed(L10n.string("当前 Wine 运行环境未就绪，无法启动内存修改助手。"))
        }

        let tokenBytes = (0..<24).map { _ in UInt8.random(in: 0...255) }
        let token = tokenBytes.map { String(format: "%02x", $0) }.joined()

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-mem-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let tokenFile = tempDir.appendingPathComponent("token")
        let readyFile = tempDir.appendingPathComponent("ready.json")
        FileManager.default.createFile(atPath: tokenFile.path, contents: Data(token.utf8), attributes: [.posixPermissions: 0o600])

        // Wine 下使用 Z: 盘映射宿主机绝对路径，避免工作目录或中文路径差异。
        let wineHelperPath = "Z:" + helperPath.replacingOccurrences(of: "/", with: "\\")
        let wineTokenPath = "Z:" + tokenFile.path.replacingOccurrences(of: "/", with: "\\")
        let wineReadyPath = "Z:" + readyFile.path.replacingOccurrences(of: "/", with: "\\")

        var env = backend.environment(prefix: prefix, options: options, fileExists: { FileManager.default.fileExists(atPath: $0) })
        env["WINEDEBUG"] = "-all"

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: backend.wineBinaryPath)
        proc.arguments = [
            wineHelperPath,
            "--port", "0",
            "--token-file", wineTokenPath,
            "--ready-file", wineReadyPath,
            "--idle-timeout", "\(idleTimeoutSeconds)",
        ]
        proc.environment = env
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            try? FileManager.default.removeItem(at: tempDir)
            throw WineMemoryError.launchFailed(
                String(format: L10n.string("无法在 Wine 容器内启动内存修改助手：%@"), error.localizedDescription)
            )
        }

        struct ReadyPayload: Decodable {
            let port: Int
            let pid: UInt32
        }

        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if let data = try? Data(contentsOf: readyFile),
               let ready = try? JSONDecoder().decode(ReadyPayload.self, from: data),
               ready.port > 0 {
                let client = WineMemoryClient(port: ready.port, token: token)
                // 确认端口可连通后再返回。
                if (try? await client.health())?.ok == true {
                    return WineMemoryHelperProcess(client: client, tempDir: tempDir)
                }
            }
            if !proc.isRunning {
                break
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }

        if proc.isRunning {
            proc.terminate()
        }
        try? FileManager.default.removeItem(at: tempDir)
        throw WineMemoryError.launchFailed(L10n.string("Windows 内存修改助手启动超时，请确认游戏已通过 Wine 正常启动。"))
    }
}
#endif
