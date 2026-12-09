import Foundation
import TsumigeyaCore

/// 管理 EasyRPG Player WebAssembly 运行时（index.js + index.wasm）。
/// 按需下载到 `<dataDir>/runtimes/easyrpg-wasm/`，避免基础 IPA 体积膨胀。
actor EasyRPGWebRuntimeManager {
    static let shared = EasyRPGWebRuntimeManager()

    static let defaultJSURL = URL(string: "https://easyrpg.org/play/index.js")!
    static let defaultWasmURL = URL(string: "https://easyrpg.org/play/index.wasm")!

    private static let wasmMagic: [UInt8] = [0x00, 0x61, 0x73, 0x6D]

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
        let jsData = try await fetchAsset(url: Self.defaultJSURL, filename: "index.js")
        guard !jsData.isEmpty, jsData.first(where: { $0 != 0x20 && $0 != 0x09 && $0 != 0x0A && $0 != 0x0D }) != 0x3C else {
            throw NSError(domain: "EasyRPG", code: 1, userInfo: [NSLocalizedDescriptionKey: L("下载 EasyRPG %@ 内容异常，请稍后重试。", "index.js")])
        }
        onProgress(0.45)

        let wasmData = try await fetchAsset(url: Self.defaultWasmURL, filename: "index.wasm")
        guard wasmData.count > 1024, wasmData.starts(with: Self.wasmMagic) else {
            throw NSError(domain: "EasyRPG", code: 2, userInfo: [NSLocalizedDescriptionKey: L("下载 EasyRPG %@ 内容异常，请稍后重试。", "index.wasm")])
        }
        onProgress(0.85)

        try jsData.write(to: dir.appendingPathComponent("index.js"), options: .atomic)
        try wasmData.write(to: dir.appendingPathComponent("index.wasm"), options: .atomic)
        onProgress(1.0)
    }

    private func fetchAsset(url: URL, filename: String) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, resp) = try await URLSession.shared.data(for: request)
        guard let http = resp as? HTTPURLResponse else {
            throw NSError(domain: "EasyRPG", code: 3, userInfo: [NSLocalizedDescriptionKey: L("下载 EasyRPG %@ 失败，请检查网络后重试。", filename)])
        }
        guard (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "EasyRPG", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: L("下载 EasyRPG %@ 失败（HTTP %lld），请检查网络后重试。", filename, http.statusCode)])
        }
        return data
    }

    func remove(dataDir: String) throws {
        let dir = runtimeDirectory(dataDir: dataDir)
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }
}
