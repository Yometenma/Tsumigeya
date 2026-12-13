import Foundation
import TsumigeyaCore

extension AppStore {
    /// 只读查询已缓存的辅助会话，不触发磁盘 IO，便于视图首帧直接展示而不闪烁加载态。
    func cachedAssistanceSession(for game: GameRecord) -> AssistanceSession? {
        guard let session = assistanceSessions[game.id],
              session.game.gamePath == game.gamePath,
              session.game.gameEngine == game.gameEngine else { return nil }
        return session
    }

    func assistanceSession(for game: GameRecord) -> AssistanceSession {
        if let session = assistanceSessions[game.id], session.game.gamePath == game.gamePath, session.game.gameEngine == game.gameEngine { return session }
        assistanceSessions[game.id]?.invalidate()
        let session = AssistanceSession(game: game, store: self)
        assistanceSessions[game.id] = session
        return session
    }

    /// 注入不了运行时的引擎（NScripter、RPG Maker 2000/2003）走这条：只改文件。
    func offlineSession(for game: GameRecord) -> OfflineSession {
        if let session = offlineSessions[game.id], session.game.gamePath == game.gamePath, session.game.gameEngine == game.gameEngine { return session }
        let session = OfflineSession(game: game, store: self)
        offlineSessions[game.id] = session
        return session
    }
}

@MainActor
enum TranslationServiceStore {
    static func fileURL(dataDir: String) -> URL {
        URL(fileURLWithPath: dataDir).appendingPathComponent("translation-service.json")
    }

    static func load(dataDir: String) throws -> (settings: TranslationServiceSettings, key: String, raw: [String: JSONValue]) {
        var settings = TranslationServiceSettings()
        var raw: [String: JSONValue] = [:]
        if !dataDir.isEmpty {
            let url = fileURL(dataDir: dataDir)
            if FileManager.default.fileExists(atPath: url.path) {
                raw = try JSONDecoder().decode([String: JSONValue].self, from: Data(contentsOf: url))
                if let b = raw["backend"]?.stringValue, let backend = TranslationBackend(rawValue: b) {
                    settings.backend = backend
                }
                settings.endpoint = raw["endpoint"]?.stringValue ?? ""
                settings.model = raw["model"]?.stringValue ?? ""
                settings.sourceLanguage = raw["sourceLanguage"]?.stringValue ?? "ja"
                settings.targetLanguage = raw["targetLanguage"]?.stringValue ?? L("简体中文")
                if let c = raw["concurrency"]?.intValue { settings.concurrency = max(1, min(16, c)) }
                if let b = raw["batchSize"]?.intValue { settings.batchSize = max(1, min(40, b)) }
                if let t = raw["temperature"]?.doubleValue { settings.temperature = max(0, min(1.5, t)) }
                if let p = raw["customPrompt"]?.stringValue { settings.customPrompt = p }
            }
        }
        let key = try TranslationCredential.read(account: settings.endpoint)
        return (settings, key, raw)
    }

    @discardableResult
    static func save(_ settings: TranslationServiceSettings, key: String, dataDir: String) throws -> [String: JSONValue] {
        guard settings.isReadyForBackend else {
            switch settings.backend {
            case .ai:
                throw AssistanceError.invalid(L("请填写完整接口地址、模型和目标语言；只允许 HTTPS 或本机 HTTP。"))
            case .deepl:
                throw AssistanceError.invalid(L("请填写有效的 DeepL / DeepLX 接口地址和目标语言；只允许 HTTPS 或本机 HTTP。"))
            case .apple, .google:
                throw AssistanceError.invalid(L("请填写目标语言。"))
            }
        }
        let url = fileURL(dataDir: dataDir)
        var raw: [String: JSONValue] = [:]
        if FileManager.default.fileExists(atPath: url.path) {
            raw = try JSONDecoder().decode([String: JSONValue].self, from: Data(contentsOf: url))
        }
        raw["backend"] = .string(settings.backend.rawValue)
        raw["endpoint"] = .string(settings.endpoint)
        raw["model"] = .string(settings.model)
        raw["sourceLanguage"] = .string(settings.sourceLanguage)
        raw["targetLanguage"] = .string(settings.targetLanguage)
        raw["concurrency"] = .int(settings.clampedConcurrency)
        raw["batchSize"] = .int(settings.clampedBatchSize)
        raw["temperature"] = .double(settings.clampedTemperature)
        raw["customPrompt"] = .string(settings.customPrompt)
        if !settings.endpoint.isEmpty {
            try TranslationCredential.save(key, account: settings.endpoint)
        }
        if let error = JSONStore.save(raw, to: url) {
            throw AssistanceError.invalid(String(format: L("密钥已保存在钥匙串，但接口设置未保存：%@"), "\(error)"))
        }
        return raw
    }
}

enum TranslationCredential {
    private static let service = "Tsumigeya.Translation"
    static func read(account: String) throws -> String {
        try KeychainCredential.read(service: service, account: account) { _ in
            AssistanceError.invalid(L("无法读取翻译密钥，请检查系统钥匙串权限。"))
        }
    }
    static func save(_ value: String, account: String) throws {
        try KeychainCredential.save(
            value,
            service: service,
            account: account,
            makeDeleteError: { _ in AssistanceError.invalid(L("无法删除钥匙串密钥。")) },
            makeSaveError: { status in AssistanceError.invalid(String(format: L("无法把密钥保存到系统钥匙串（%@）。"), "\(status)")) }
        )
    }
}
