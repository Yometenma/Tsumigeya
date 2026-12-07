import Foundation
import TsumigeyaCore

/// 管理 EasyRPG Player WebAssembly 运行时（index.js + index.wasm）。
/// 按需下载到 `<dataDir>/runtimes/easyrpg-wasm/`，避免基础 IPA 体积膨胀。
actor EasyRPGWebRuntimeManager {
    static let shared = EasyRPGWebRuntimeManager()

    /// 官方 EasyRPG Web Player 静态产物地址（Emscripten 构建）。
    static let defaultJSURL = URL(string: "https://easyrpg.org/play/pr/index.js")!
    static let defaultWasmURL = URL(string: "https://easyrpg.org/play/pr/index.wasm")!

    func runtimeDirectory(dataDir: String) -> URL {
        URL(fileURLWithPath: dataDir, isDirectory: true)
            .appendingPathComponent("runtimes/easyrpg-wasm", isDirectory: true)
    }

    func isInstalled(dataDir: String) -> Bool {
        let dir = runtimeDirectory(dataDir: dataDir)
        let fm = FileManager.default
        return fm.fileExists(atPath: dir.appendingPathComponent("index.js").path)
            && fm.fileExists(atPath: dir.appendingPathComponent("index.wasm").path)
    }

    func install(dataDir: String, onProgress: @Sendable (Double) -> Void) async throws {
        let dir = runtimeDirectory(dataDir: dataDir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        onProgress(0.1)
        let (jsData, jsResp) = try await URLSession.shared.data(from: Self.defaultJSURL)
        guard let httpJS = jsResp as? HTTPURLResponse, (200..<300).contains(httpJS.statusCode), !jsData.isEmpty else {
            throw NSError(domain: "EasyRPG", code: 1, userInfo: [NSLocalizedDescriptionKey: L("下载 EasyRPG index.js 失败，请检查网络或改用手动导入。")])
        }
        onProgress(0.45)

        let (wasmData, wasmResp) = try await URLSession.shared.data(from: Self.defaultWasmURL)
        guard let httpWasm = wasmResp as? HTTPURLResponse, (200..<300).contains(httpWasm.statusCode), wasmData.count > 1024 else {
            throw NSError(domain: "EasyRPG", code: 2, userInfo: [NSLocalizedDescriptionKey: L("下载 EasyRPG index.wasm 失败，请检查网络或改用手动导入。")])
        }
        onProgress(0.85)

        try jsData.write(to: dir.appendingPathComponent("index.js"), options: .atomic)
        try wasmData.write(to: dir.appendingPathComponent("index.wasm"), options: .atomic)
        onProgress(1.0)
    }

    func remove(dataDir: String) throws {
        let dir = runtimeDirectory(dataDir: dataDir)
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }
}
