import AppKit
import Security
import SwiftUI
import Observation
import TsumigeyaCore

@MainActor
@Observable
final class AssistanceSession {
    let game: GameRecord
    let dataDirectory: String
    weak var store: AppStore?
    var project: RPGMakerProject?
    var catalog: TranslationCatalog?
    var options = AssistanceOptions()
    var service = TranslationServiceSettings()
    var key = ""
    var installed = false
    var busy = false
    var message = ""
    var error: String?
    var liveState: AssistanceSnapshot?
    var liveMessage = L("请应用辅助后通过启动器进入游戏。")
    var pendingCommand: String?
    var isTestingService = false
    var serviceTestStatus: (ok: Bool, text: String)?
    var isFetchingModels = false
    var availableModels: [String] = []
    var isGeneratingGlossary = false
    private var sentAt: Date?
    private var appliedOptions: AssistanceOptions?
    private var appliedCatalogDigest: String?
    private var serviceTestTask: Task<Void, Never>?
    private var fetchModelsTask: Task<Void, Never>?

    private var task: Task<Void, Never>?
    private var valid = true
    private var serviceRaw: [String: JSONValue] = [:]

    /// 基于当前配置/译文摘要与上次注入基线直接比较得出，不维护手工 dirty 标志。
    var hasUnappliedChanges: Bool {
        guard installed else { return false }
        return options != appliedOptions || Self.catalogDigest(catalog) != appliedCatalogDigest
    }

    var isTranslationActive: Bool { installed && options.translation }
    var isCheatsActive: Bool { installed && options.cheats }

    /// 当前所选翻译后端是否已就绪（Apple 离线机翻与 Google 机翻零配置即可就绪）。
    var isServiceConfigured: Bool {
        switch service.backend {
        case .apple, .google:
            return !service.targetLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .deepl:
            return service.url != nil
                && serviceRaw["endpoint"]?.stringValue == service.endpoint
                && serviceRaw["targetLanguage"]?.stringValue == service.targetLanguage
        case .ai:
            return service.url != nil
                && !service.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && serviceRaw["endpoint"]?.stringValue == service.endpoint
                && serviceRaw["model"]?.stringValue == service.model
                && serviceRaw["targetLanguage"]?.stringValue == service.targetLanguage
        }
    }

    /// 仅比较与翻译相关的状态（排版选项与译文表），用于翻译窗口判断是否需要「更新游戏内译文」。
    var hasUnappliedTranslationChanges: Bool {
        guard isTranslationActive else { return false }
        return options.fontScale != appliedOptions?.fontScale
            || options.fontFamily != appliedOptions?.fontFamily
            || options.wordWrap != appliedOptions?.wordWrap
            || options.displayMode != appliedOptions?.displayMode
            || Self.catalogDigest(catalog) != appliedCatalogDigest
    }

    var hasUnappliedDictionaryOnly: Bool {
        guard isTranslationActive else { return false }
        return Self.catalogDigest(catalog) != appliedCatalogDigest
    }

    /// 一键开启或关闭游戏内翻译；关闭时若修改器仍开启则保留修改器，否则彻底还原原始入口。
    func setTranslationEnabled(_ enabled: Bool) {
        guard !busy else { return }
        options.translation = enabled
        if enabled || options.cheats {
            apply()
        } else if installed {
            restore()
        }
    }

    /// 一键开启或关闭游戏修改器；关闭时若翻译仍开启则保留翻译，否则彻底还原原始入口。
    func setCheatsEnabled(_ enabled: Bool) {
        guard !busy else { return }
        options.cheats = enabled
        if enabled || options.translation {
            apply()
        } else if installed {
            restore()
        }
    }

    /// 游戏运行中热更新译文字典，无需重启游戏（游戏内脚本每 1.5 秒检测文件变更自动重载）。
    func hotUpdateTranslations() {
        operation {
            guard isCurrent, let project, isTranslationActive, let catalog else { return }
            try AssistanceInstaller.updateTranslations(project, translations: catalog.dictionary)
            appliedCatalogDigest = Self.catalogDigest(catalog)
            message = L("已热更新译文到运行中的游戏，无需重启。")
        }
    }

    static func catalogDigest(_ catalog: TranslationCatalog?) -> String {
        let dict = catalog?.dictionary ?? [:]
        guard !dict.isEmpty else { return "" }
        var combined = Data()
        for key in dict.keys.sorted() {
            combined.append(Data(key.utf8))
            combined.append(0)
            combined.append(Data((dict[key] ?? "").utf8))
            combined.append(10)
        }
        return SHA256.hex([UInt8](combined))
    }

    init(game: GameRecord, store: AppStore) { self.game = game; self.store = store; dataDirectory = store.dataDir; reload() }
    var running: Bool { store?.runningGames[game.id] != nil }
    var isCurrent: Bool {
        valid && store?.dataDir == dataDirectory && store?.game(id: game.id)?.gamePath == game.gamePath && store?.game(id: game.id)?.gameEngine == game.gameEngine && store?.assistanceSessions[game.id] === self
    }
    func invalidate() {
        liveState = nil; pendingCommand = nil; valid = false
        task?.cancel(); task = nil
        serviceTestTask?.cancel(); serviceTestTask = nil
        fetchModelsTask?.cancel(); fetchModelsTask = nil
        isTestingService = false; isFetchingModels = false; isGeneratingGlossary = false; busy = false
    }
    private func operation(_ body: () throws -> Void) { error = nil; do { try body() } catch { self.error = error.localizedDescription } }
    func reload() {
        guard !busy else { return }
        project = nil; catalog = nil
        operation {
            guard ["nwjs", "mkxpz", "renpy", "tyrano"].contains(game.gameEngine) else { throw AssistanceError.invalid(L("当前引擎尚未接入翻译与作弊；可启动不代表可修改游戏状态。")) }
            let project = try RPGMakerProject.detect(folder: DetectPath.gameDirForFiles(game.gamePath))
            let loaded = try TranslationFiles.load(project: project, dataDir: store?.dataDir ?? "")
            let installedOptions = try AssistanceInstaller.options(project)
            self.project = project; catalog = loaded
            if let options = installedOptions {
                self.options = options
                installed = true
                appliedOptions = options
                appliedCatalogDigest = Self.catalogDigest(loaded)
            } else {
                installed = false
                options = .init()
                appliedOptions = nil
                appliedCatalogDigest = nil
            }
            let loadedService = try TranslationServiceStore.load(dataDir: store?.dataDir ?? "")
            serviceRaw = loadedService.raw
            service = loadedService.settings
            key = loadedService.key
            serviceTestStatus = nil
        }
    }
    func refreshLive() {
        guard isCurrent, let project, project.usesFileBridge, installed, options.cheats else { liveState = nil; pendingCommand = nil; return }
        do {
            let snapshot = try AssistanceBridge.read(project)
            liveState = snapshot
            if let pendingCommand, snapshot.ack == pendingCommand {
                self.pendingCommand = nil
                liveMessage = snapshot.error ?? L("游戏已确认操作。")
            } else if pendingCommand != nil, let sentAt, Date.now.timeIntervalSince(sentAt) > 6 {
                pendingCommand = nil; liveMessage = L("游戏未确认操作，请刷新数值后核对，勿直接重复修改。")
            } else if pendingCommand == nil { liveMessage = snapshot.ready ? (snapshot.error ?? L("已连接当前游戏。")) : L("请先进入游戏或读取存档。") }
        } catch {
            liveState = nil; liveMessage = error.localizedDescription
            if pendingCommand != nil, let sentAt, Date.now.timeIntervalSince(sentAt) > 6 {
                pendingCommand = nil
                liveMessage = L("连接已中断，无法确认刚才的操作；重连后请先核对数值。")
            }
        }
    }
    func sendLive(action: String, key: String, value: String) {
        guard isCurrent, let project, let liveState, pendingCommand == nil else { return }
        do {
            let parsed = action == "reset" || action == "unlock" ? JSONValue.null : try JSONDecoder().decode(JSONValue.self, from: Data(value.utf8))
            pendingCommand = try AssistanceBridge.send(project, snapshot: liveState, action: action, key: key, value: parsed)
            sentAt = .now; liveMessage = L("等待游戏确认……")
        } catch { liveMessage = error.localizedDescription }
    }
    func endpointChanged() {
        key = ""
        serviceTestStatus = nil
        availableModels = []
        do { key = try TranslationCredential.read(account: service.endpoint) }
        catch { self.error = error.localizedDescription }
    }
    func applyPreset(_ preset: TranslationProviderPreset) {
        service.endpoint = preset.endpoint
        service.model = preset.defaultModel
        service.concurrency = preset.recommendedConcurrency
        service.batchSize = preset.recommendedBatchSize
        endpointChanged()
    }
    func saveService() {
        operation {
            guard isCurrent, let dataDir = store?.dataDir else { return }
            serviceRaw = try TranslationServiceStore.save(service, key: key, dataDir: dataDir)
            message = L("翻译接口已保存；密钥只存放在系统钥匙串。")
        }
    }
    func testService() {
        serviceTestTask?.cancel()
        isTestingService = true
        serviceTestStatus = nil
        let currentSettings = service
        let currentKey = key
        serviceTestTask = Task { [weak self] in
            do {
                let ms = try await TranslationService(settings: currentSettings, key: currentKey).testConnection()
                guard let self, self.isCurrent, !Task.isCancelled else { return }
                self.serviceTestStatus = (true, String(format: L("连接成功（%lld ms）"), Int64(ms)))
            } catch {
                guard let self, self.isCurrent, !Task.isCancelled else { return }
                self.serviceTestStatus = (false, error.localizedDescription)
            }
            self?.isTestingService = false
        }
    }
    func fetchModels() {
        fetchModelsTask?.cancel()
        isFetchingModels = true
        let currentSettings = service
        let currentKey = key
        fetchModelsTask = Task { [weak self] in
            do {
                let models = try await TranslationService(settings: currentSettings, key: currentKey).fetchModels()
                guard let self, self.isCurrent, !Task.isCancelled else { return }
                self.availableModels = models
                if self.service.model.isEmpty, let first = models.first {
                    self.service.model = first
                }
                self.serviceTestStatus = (true, String(format: L("已获取 %lld 个可用模型"), Int64(models.count)))
            } catch {
                guard let self, self.isCurrent, !Task.isCancelled else { return }
                self.serviceTestStatus = (false, error.localizedDescription)
            }
            self?.isFetchingModels = false
        }
    }
    func extract() {
        guard !busy, let project else { return }
        busy = true; error = nil; message = L("正在提取对话、选项和数据库文字……")
        task = Task { [weak self] in
            do {
                let entries = try await Task.detached(priority: .userInitiated) { try AssistanceModules.extract(project) }.value
                guard let self, self.isCurrent, !Task.isCancelled else { self?.busy = false; return }
                var next = self.catalog ?? TranslationCatalog(identity: project.identity)
                next.merge(entries); try self.persist(next)
                self.message = String(format: L("已提取并保存 %@ 条去重文本；已有译文和手动修订均保留。"), "\(entries.count)")
            } catch { if let self, self.isCurrent { self.error = error.localizedDescription } }
            self?.busy = false
        }
    }
    private func persist(_ next: TranslationCatalog) throws {
        guard isCurrent, let store, let project else { throw AssistanceError.invalid(L("游戏已移除或路径已改变，已停止写入。")) }
        let gameURL = URL(fileURLWithPath: store.dataDir).appendingPathComponent("games.json")
        guard case .loaded(let map) = JSONStore.load(GameMap.self, from: gameURL, quarantineCorrupt: false),
              map.games[game.id]?.gamePath == game.gamePath, map.games[game.id]?.gameEngine == game.gameEngine else {
            throw AssistanceError.invalid(L("磁盘上的游戏记录已改变，已停止保存译文。"))
        }
        try TranslationFiles.save(next, project: project, dataDir: store.dataDir)
        catalog = next
    }
    func importFile(_ url: URL) {
        guard !busy else { return }
        operation {
            guard let project else { return }
            let report = try TranslationFiles.importedLenient(Data(contentsOf: url), fileExtension: url.pathExtension)
            var next = catalog ?? .init(identity: project.identity); next.merge(report.entries)
            try persist(next)
            if report.skippedEmpty > 0 || report.skippedInvalid > 0 {
                message = String(format: L("已导入 %lld 条译文（跳过空条目 %lld 条、控制符异常 %lld 条）。"), Int64(report.entries.count), Int64(report.skippedEmpty), Int64(report.skippedInvalid))
            } else {
                message = String(format: L("已导入 %@ 条译文。关闭游戏后点击「应用到游戏」生效。"), "\(report.entries.count)")
            }
        }
    }
    func exportFile(_ url: URL, includeUntranslated: Bool = false) {
        operation {
            guard let catalog else { return }
            let dict: [String: String]
            if includeUntranslated {
                dict = Dictionary(catalog.entries.map { ($0.source, $0.target) }, uniquingKeysWith: { _, last in last })
            } else {
                dict = catalog.dictionary
            }
            try JSONStore.defaultEncoder.encode(dict).write(to: url, options: .atomic)
            message = L("译文字典已导出。")
        }
    }
    func edit(source: String, target: String) {
        operation {
            guard !busy, var next = catalog, let i = next.entries.firstIndex(where: { $0.source == source }) else { return }
            if !target.isEmpty { try TranslationTokens.validate(source: source, target: target) }
            next.entries[i].target = target; next.entries[i].failure = nil
            try persist(next)
            if isTranslationActive && running, let project {
                try? AssistanceInstaller.updateTranslations(project, translations: next.dictionary)
                appliedCatalogDigest = Self.catalogDigest(next)
                message = L("修订已保存并热更新到运行中的游戏。")
            } else {
                message = L("修订已保存。点击「应用到游戏」更新游戏中的译文。")
            }
        }
    }
    func addGlossaryTerm(source: String, target: String, note: String? = nil) {
        operation {
            guard !busy, var next = catalog else { return }
            let src = source.trimmingCharacters(in: .whitespacesAndNewlines)
            let dst = target.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !src.isEmpty, !dst.isEmpty else { throw AssistanceError.invalid(L("术语原文和译文不能为空。")) }
            next.mergeGlossary([.init(source: src, target: dst, note: note?.trimmingCharacters(in: .whitespacesAndNewlines))])
            try persist(next)
            message = L("术语已保存。")
        }
    }
    func removeGlossaryTerm(source: String) {
        operation {
            guard !busy, var next = catalog else { return }
            next.glossary.removeAll { $0.source == source }
            try persist(next)
        }
    }
    func generateGlossary() {
        guard !busy, !isGeneratingGlossary, let catalog, !catalog.entries.isEmpty else { return }
        guard isServiceConfigured else { error = L("请先保存翻译接口；更改服务地址后需重新核对密钥。"); return }
        isGeneratingGlossary = true
        busy = true
        error = nil
        message = L("正在用 AI 扫描角色、地名与物品名称生成统一术语表……")
        let svc = TranslationService(settings: service, key: key)
        let entries = catalog.entries
        task = Task { [weak self] in
            do {
                let terms = try await svc.extractGlossary(from: entries)
                guard let self, self.isCurrent, !Task.isCancelled else {
                    self?.isGeneratingGlossary = false; self?.busy = false; return
                }
                var next = self.catalog ?? TranslationCatalog(identity: catalog.identity)
                next.mergeGlossary(terms)
                try self.persist(next)
                self.message = String(format: L("已提取并合并 %lld 条专有名词术语。"), Int64(terms.count))
            } catch {
                if let self, self.isCurrent, !Task.isCancelled { self.error = error.localizedDescription }
            }
            self?.isGeneratingGlossary = false
            self?.busy = false
        }
    }
    func pause() { task?.cancel(); message = L("正在暂停；已保存的译文会保留。") }

    private struct BatchOutcome: Sendable {
        let sources: [String]
        let targets: [String?]
        let failures: [String?]
        let stopForService: Bool
    }

    /// Apple 离线翻译（由 `.translationTask` 在其自身隔离域内调用 `TranslationSession`，不跨 actor 传递非 Sendable 会话）。
    func beginAppleOfflineSession(onlyFailures: Bool, followGame: Bool) -> [TranslationEntry]? {
        guard !busy, let catalog, (!catalog.entries.isEmpty || followGame) else { return nil }
        if followGame && (!installed || !options.translation) {
            error = L("请先启用文字翻译并应用到游戏。")
            return nil
        }
        let pending = catalog.entries.filter { $0.target.isEmpty && (!onlyFailures || $0.failure != nil) }
        guard !pending.isEmpty || followGame else {
            message = L("没有需要翻译的条目。")
            return nil
        }
        busy = true; error = nil
        return pending
    }

    func commitAppleOfflineBatch(slice: [TranslationEntry], protectedTokens: [[String]],
                                 rawOutputs: [String], processed: Int, totalInPass: Int,
                                 startedAt: Date, finishedInRun: Int, followGame: Bool) -> Bool {
        guard isCurrent, var next = catalog else { return false }
        for (i, entry) in slice.enumerated() {
            guard let entryIdx = next.entries.firstIndex(where: { $0.source == entry.source }) else { continue }
            do {
                let restored = try TranslationTokens.restoreForMT(rawOutputs[i].trimmingCharacters(in: .whitespacesAndNewlines), tokens: protectedTokens[i])
                try TranslationTokens.validate(source: entry.source, target: restored)
                next.entries[entryIdx].target = restored
                next.entries[entryIdx].failure = nil
            } catch {
                next.entries[entryIdx].target = ""
                next.entries[entryIdx].failure = error.localizedDescription
            }
        }
        let elapsed = max(0.3, Date().timeIntervalSince(startedAt))
        let rate = Double(finishedInRun) / elapsed
        let remaining = max(0, totalInPass - processed)
        let etaSeconds = rate > 0.05 ? Int(Double(remaining) / rate) : 0
        let etaStr = etaSeconds >= 60 ? String(format: L("约 %lld 分 %lld 秒"), Int64(etaSeconds / 60), Int64(etaSeconds % 60)) : String(format: L("约 %lld 秒"), Int64(etaSeconds))
        message = String(format: L("正在离线翻译 %lld / %lld（%.1f 条/秒，剩余 %@）"), Int64(processed), Int64(totalInPass), rate, etaStr)
        do {
            try persist(next)
            if (followGame || (isTranslationActive && running)), let project {
                try AssistanceInstaller.updateTranslations(project, translations: next.dictionary)
                appliedCatalogDigest = Self.catalogDigest(next)
            }
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func finishAppleOfflineSession(cancelled: Bool, failure: String? = nil) {
        guard isCurrent else { return }
        busy = false
        if let failure {
            error = failure
        } else if cancelled {
            message = L("已暂停，继续时只处理未完成的条目。")
        } else if error == nil {
            message = String(format: L("翻译任务结束。已完成 %@ 条，失败 %@ 条。点击「应用到游戏」生效。"), "\(catalog?.completed ?? 0)", "\(catalog?.entries.filter { $0.failure != nil }.count ?? 0)")
        }
    }

    func setAppleOfflineTask(_ newTask: Task<Void, Never>?) {
        task = newTask
    }

    func translate(onlyFailures: Bool = false, followGame: Bool = false) {
        guard !busy, let catalog, (!catalog.entries.isEmpty || followGame) else { return }
        guard isServiceConfigured else { error = L("请先保存翻译接口；更改服务地址后需重新核对密钥。"); return }
        if service.backend == .apple {
            error = L("Apple 离线机翻由系统翻译会话直接驱动，请点击翻译按钮启动。")
            return
        }
        if followGame && (!installed || !options.translation) { error = L("请先启用文字翻译并应用到游戏。"); return }
        let translationService = TranslationService(settings: service, key: key)
        let customTranslateText = store?.translateAssistanceText
        let customTranslateBatch = store?.translateAssistanceBatch
        let useDefaultBatch = store?.usesDefaultBatchTranslator ?? true
        let batchSize = service.clampedBatchSize
        let concurrency = customTranslateBatch == nil ? 1 : service.clampedConcurrency

        var pending = catalog.entries.filter { $0.target.isEmpty && (!onlyFailures || $0.failure != nil) }
        guard !pending.isEmpty || followGame else { message = L("没有需要翻译的条目。"); return }
        busy = true; error = nil

        task = Task { [weak self] in
            var attempted = Set<String>()
            let startedAt = Date()
            var finishedInRun = 0
            while !Task.isCancelled {
                guard let self, self.isCurrent else { break }
                if pending.isEmpty {
                    guard followGame, let project = self.project else { break }
                    do {
                        let captured = try AssistanceInstaller.capturedText(project)
                        var next = self.catalog ?? TranslationCatalog(identity: project.identity)
                        let count = next.entries.count; next.merge(captured)
                        if count != next.entries.count { try self.persist(next) }
                        pending = next.entries.filter { $0.target.isEmpty && !attempted.contains($0.source) }
                        if pending.isEmpty {
                            self.message = L("正在等待游戏中的新文本；已缓存译文可离线使用。可点击暂停结束跟随补译。")
                            try await Task.sleep(for: .seconds(2)); continue
                        }
                    } catch {
                        if !Task.isCancelled { self.error = error.localizedDescription }
                        break
                    }
                }

                let totalInPass = pending.count
                let glossarySnapshot = self.catalog?.glossary ?? []
                var batches: [[TranslationEntry]] = []
                var idx = 0
                while idx < pending.count {
                    let end = min(idx + batchSize, pending.count)
                    let slice = Array(pending[idx..<end])
                    for e in slice { attempted.insert(e.source) }
                    batches.append(slice)
                    idx = end
                }
                pending = []

                var nextBatchIndex = 0
                var processedInPass = 0
                var stopForService = false

                await withTaskGroup(of: BatchOutcome.self) { group in
                    func enqueueOne() {
                        guard nextBatchIndex < batches.count, !stopForService, !Task.isCancelled else { return }
                        let slice = batches[nextBatchIndex]
                        nextBatchIndex += 1
                        let sources = slice.map(\.source)
                        let items = slice.map { entry in
                            TranslationBatchItem(source: entry.source, context: entry.contexts.prefix(2).joined(separator: " / "))
                        }
                        let matchedGlossary: [GlossaryTerm] = glossarySnapshot.filter { term in
                            !term.source.isEmpty && !term.target.isEmpty && sources.contains(where: { $0.contains(term.source) })
                        }
                        let limitedGlossary = Array(matchedGlossary.prefix(30))

                        group.addTask {
                            var targets = [String?](repeating: nil, count: slice.count)
                            var failures = [String?](repeating: nil, count: slice.count)
                            var fatalStop = false
                            if slice.count > 1, let batchFn = customTranslateBatch {
                                do {
                                    let translated: [String]
                                    if useDefaultBatch {
                                        translated = try await translationService.translateBatch(items, glossary: limitedGlossary)
                                    } else {
                                        translated = try await batchFn(translationService, sources)
                                    }
                                    if translated.count == slice.count {
                                        for (i, text) in translated.enumerated() {
                                            do { try TranslationTokens.validate(source: sources[i], target: text); targets[i] = text }
                                            catch { failures[i] = error.localizedDescription }
                                        }
                                    }
                                } catch let http as TranslationHTTPFailure where !http.retryable {
                                    fatalStop = true
                                } catch {
                                    // 批量失败退回逐条，避免误判。
                                }
                            }
                            if !fatalStop {
                                for i in slice.indices where targets[i] == nil {
                                    if Task.isCancelled { break }
                                    var result: String?, failure: String?
                                    for attempt in 0..<3 {
                                        do {
                                            if let textFn = customTranslateText, !useDefaultBatch {
                                                result = try await textFn(translationService, sources[i])
                                            } else if let textFn = customTranslateText, customTranslateBatch == nil {
                                                result = try await textFn(translationService, sources[i])
                                            } else {
                                                result = try await translationService.translate(sources[i], context: items[i].context, glossary: limitedGlossary)
                                            }
                                            failure = nil; break
                                        } catch {
                                            failure = error.localizedDescription
                                            if let http = error as? TranslationHTTPFailure, !http.retryable { fatalStop = true; break }
                                            if Task.isCancelled { break }
                                            if attempt < 2 { try? await Task.sleep(for: .seconds(attempt + 1)) }
                                        }
                                    }
                                    targets[i] = result; failures[i] = failure
                                    if fatalStop { break }
                                }
                            }
                            return BatchOutcome(sources: sources, targets: targets, failures: failures, stopForService: fatalStop)
                        }
                    }

                    let initialWorkers = min(concurrency, batches.count)
                    for _ in 0..<initialWorkers { enqueueOne() }

                    while let outcome = await group.next() {
                        guard self.isCurrent, !Task.isCancelled else { group.cancelAll(); break }
                        guard var next = self.catalog else { group.cancelAll(); break }
                        for (i, source) in outcome.sources.enumerated() {
                            guard let entryIndex = next.entries.firstIndex(where: { $0.source == source }) else { continue }
                            next.entries[entryIndex].target = outcome.targets[i] ?? ""
                            next.entries[entryIndex].failure = outcome.failures[i]
                        }
                        processedInPass += outcome.sources.count
                        finishedInRun += outcome.sources.count
                        let elapsed = max(0.5, Date().timeIntervalSince(startedAt))
                        let rate = Double(finishedInRun) / elapsed
                        let remaining = max(0, totalInPass - processedInPass)
                        let etaSeconds = rate > 0.05 ? Int(Double(remaining) / rate) : 0
                        let etaStr = etaSeconds >= 60 ? String(format: L("约 %lld 分 %lld 秒"), Int64(etaSeconds / 60), Int64(etaSeconds % 60)) : String(format: L("约 %lld 秒"), Int64(etaSeconds))
                        self.message = String(format: L("正在翻译 %lld / %lld（%.1f 条/秒，剩余 %@）"), Int64(processedInPass), Int64(totalInPass), rate, etaStr)

                        do {
                            try self.persist(next)
                            if (followGame || (self.isTranslationActive && self.running)), let project = self.project {
                                try AssistanceInstaller.updateTranslations(project, translations: next.dictionary)
                                self.appliedCatalogDigest = Self.catalogDigest(next)
                            }
                        } catch {
                            self.error = String(format: L("已停止翻译：%@"), "\(error.localizedDescription)")
                            stopForService = true
                            group.cancelAll()
                            break
                        }
                        if outcome.stopForService {
                            stopForService = true
                            self.error = L("翻译服务拒绝请求，已停止队列。请检查地址、模型、余额或密钥后重试。")
                            group.cancelAll()
                            break
                        }
                        enqueueOne()
                    }
                }
                if stopForService || self.error != nil { break }
            }
            guard let self, self.isCurrent else { return }
            self.busy = false
            if Task.isCancelled { self.message = L("已暂停，继续时只处理未完成的条目。") }
            else if self.error == nil { self.message = String(format: L("翻译任务结束。已完成 %@ 条，失败 %@ 条。点击「应用到游戏」生效。"), "\(self.catalog?.completed ?? 0)", "\(self.catalog?.entries.filter { $0.failure != nil }.count ?? 0)") }
        }
    }
    func apply() {
        operation {
            guard isCurrent, let project, let store else { return }
            store.refreshRunning()
            try AssistanceInstaller.configure(project, options: options, translations: catalog?.dictionary ?? [:], running: running)
            installed = true
            appliedOptions = options
            appliedCatalogDigest = Self.catalogDigest(catalog)
            message = project.usesFileBridge ? L("辅助功能已应用，下次启动游戏生效。进入游戏后，在下方作弊工具中搜索和编辑数值。") : L("辅助功能已应用，下次启动游戏生效。作弊面板可在游戏右上角或按 ⇧F8 打开。")
        }
    }
    func restore() {
        operation {
            guard isCurrent, let project, let store else { return }
            store.refreshRunning(); try AssistanceInstaller.restore(project, running: running)
            installed = false; options = .init(); appliedOptions = nil; appliedCatalogDigest = nil; liveState = nil; pendingCommand = nil
            message = L("辅助功能已移除；译文目录仍保留。存档里的修改不会因此撤销。")
        }
    }
}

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
    static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Tsumigeya.Translation", kSecAttrAccount as String: account]
    }
    static func read(account: String) throws -> String {
        guard !account.isEmpty else { return "" }
        var q = query(account); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?; let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8) else { throw AssistanceError.invalid(L("无法读取翻译密钥，请检查系统钥匙串权限。")) }
        return value
    }
    static func save(_ value: String, account: String) throws {
        let q = query(account)
        if value.isEmpty { let status = SecItemDelete(q as CFDictionary); guard status == errSecSuccess || status == errSecItemNotFound else { throw AssistanceError.invalid(L("无法删除钥匙串密钥。")) }; return }
        let attrs = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound { var item = q; item.merge(attrs) { _, new in new }; item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly; status = SecItemAdd(item as CFDictionary, nil) }
        guard status == errSecSuccess else { throw AssistanceError.invalid(String(format: L("无法把密钥保存到系统钥匙串（%@）。"), "\(status)")) }
    }
}
