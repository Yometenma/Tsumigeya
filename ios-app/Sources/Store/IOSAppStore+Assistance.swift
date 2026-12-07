import Foundation
import TsumigeyaCore

extension IOSAppStore {

    func detectAssistanceProject(for game: GameRecord) -> AssistanceProject? {
        let folder = DetectPath.gameDirForFiles(game.gamePath)
        return try? AssistanceProject.detect(folder: folder)
    }

    func currentAssistanceOptions(for game: GameRecord) -> AssistanceOptions? {
        guard let project = detectAssistanceProject(for: game) else { return nil }
        return try? AssistanceInstaller.options(project)
    }

    func applyAssistance(options: AssistanceOptions, for game: GameRecord) async throws {
        guard !isGameRunning(game.id) else {
            throw AssistanceError.invalid(L("游戏正在运行，请先退出游戏再修改翻译或修改器配置。"))
        }
        guard let project = detectAssistanceProject(for: game) else {
            throw AssistanceError.invalid(L("当前作品暂不支持游戏内辅助注入。"))
        }
        let dir = dataDir
        try await Task.detached(priority: .userInitiated) {
            let catalog = (try? TranslationFiles.load(project: project, dataDir: dir)) ?? TranslationCatalog(identity: project.identity)
            try AssistanceInstaller.configure(
                project,
                options: options,
                translations: catalog.dictionary,
                running: false)
        }.value
        statusBanner = L("已应用辅助配置。")
    }

    func removeAssistance(for game: GameRecord) async throws {
        guard !isGameRunning(game.id) else {
            throw AssistanceError.invalid(L("游戏正在运行，请先退出游戏再移除辅助。"))
        }
        guard let project = detectAssistanceProject(for: game) else { return }
        try await Task.detached(priority: .userInitiated) {
            try AssistanceInstaller.restore(project, running: false)
        }.value
        statusBanner = L("已恢复游戏原始页面并移除辅助。")
    }

    func buildTranslationService() -> TranslationService {
        let key = IOSKeychain.read(account: "translation-api-key")
        var settings = TranslationServiceSettings()
        settings.backend = translationBackend
        settings.endpoint = translationEndpoint
        settings.model = translationModel
        settings.targetLanguage = translationTargetLanguage
        return TranslationService(settings: settings, key: key)
    }

    /// 供 LocalGameServer 实时翻译桥接调用：把游戏运行期捕获的缺失词送往翻译接口并增量写回词典。
    func translateMissingTexts(_ texts: [String], for game: GameRecord) async throws -> [String: String] {
        guard !texts.isEmpty, let project = detectAssistanceProject(for: game) else { return [:] }
        let service = buildTranslationService()
        let dir = dataDir

        var catalog = (try? TranslationFiles.load(project: project, dataDir: dir)) ?? TranslationCatalog(identity: project.identity)
        let existingDict = catalog.dictionary
        let pending = texts.filter { (existingDict[$0] ?? "").isEmpty }
        guard !pending.isEmpty else { return existingDict }

        let translated = try await service.translateBatch(pending)
        var incoming: [TranslationEntry] = []
        for (source, target) in zip(pending, translated) {
            let clean = target.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            incoming.append(TranslationEntry(source: source, target: clean, contexts: ["iOS 实时捕获"]))
        }
        catalog.merge(incoming)
        try TranslationFiles.save(catalog, project: project, dataDir: dir)
        try? AssistanceInstaller.updateTranslations(project, translations: catalog.dictionary)
        return catalog.dictionary
    }
}
