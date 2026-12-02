// 应用组装、界面入口及跨功能协调；功能对象分别拥有自己的状态和任务。
// 写入仍经状态层进入 Core，不能让 View 自行修改文件后再手动拼接刷新。
import Foundation
import SwiftUI
import Observation
import TsumigeyaCore

@MainActor
@Observable
final class AppStore {
    var assistanceSessions: [String: AssistanceSession] = [:]
    /// 只能改文件的引擎（NScripter、RPG Maker 2000/2003）用它，与注入会话分开。
    var offlineSessions: [String: OfflineSession] = [:]
    var translateAssistanceText: @Sendable (TranslationService, String) async throws -> String = { service, source in
        try await service.translate(source)
    }
    /// 批量通道；nil 表示退回逐条。整批不可用时驱动层仍会逐条重试，不会少翻。
    var translateAssistanceBatch: (@Sendable (TranslationService, [String]) async throws -> [String])? = { service, sources in
        try await service.translateBatch(sources)
    }
    let library = GameLibraryState()
    let metadata: LibraryMetadataStore
    let batchMetadata: BatchMetadataCoordinator
    private var saveSessions: [String: SaveSession] = [:]

    init(dlsiteService: DLsiteService? = nil) {
        metadata = LibraryMetadataStore(service: dlsiteService)
        batchMetadata = BatchMetadataCoordinator(metadata: metadata)
        metadata.languagePreference = { [weak self] in
            guard let self else { return nil }
            return MetadataLanguagePreference(
                preferred: MetadataLanguage(rawValue: self.settingString(.metadataPreferredLanguage)) ?? .simplifiedChinese,
                fallback: MetadataLanguage(rawValue: self.settingString(.metadataFallbackLanguage)))
        }
        metadata.aiService = { [weak self] in
            guard let self else { throw MetadataFailure(L("游戏库已关闭。")) }
            return MetadataAIService(settings: self.metadataAPISettings,
                                     key: try MetadataCredential.read(endpoint: self.metadataAPISettings.endpoint))
        }
        metadata.searchProvider = { [weak self] in self?.metadataSearchSettings.provider ?? .disabled }
        metadata.searchService = { [weak self] in
            guard let self else { throw MetadataFailure(L("游戏库已关闭。")) }
            let settings = self.metadataSearchSettings
            return MetadataSearchService(settings: settings, key: try MetadataCredential.read(endpoint: settings.effectiveEndpoint, search: true))
        }
        metadata.currentGame = { [weak self] id in self?.game(id: id) }
        metadata.readMeta = { [weak self] id in self?.library.metadata(for: id) }
        metadata.didSave = { [weak self] id, meta, raw in self?.library.metadataDidSave(gameId: id, meta: meta, raw: raw) }
    }

    var manualRJFor: String?
    var isBatchMetaPresented = false

    func reportMetadataSaveFailure(_ message: String?) { lastAddGameError = message }

    func saveSession(for game: GameRecord) -> SaveSession {
        // 尚未销毁的旧视图不能用过期记录替换或使当前会话失效。
        guard self.game(id: game.id) == game else {
            let stale = SaveSession(game: game, store: self)
            stale.invalidate()
            return stale
        }
        if let session = saveSessions[game.id], session.game == game { return session }
        saveSessions.removeValue(forKey: game.id)?.invalidate()
        let session = SaveSession(game: game, store: self)
        saveSessions[game.id] = session
        return session
    }

    // MARK: - 已发布状态

    var games: [GameRecord] { library.games }
    private(set) var dataDir: String = ""
    private(set) var isLoading = true

    /// 当前这一轮 `load()` 的令牌。旧任务回来时对不上就整体丢弃。
    ///
    /// ⚠️ 只判 `dataDir` 是不够的：连续两次 `load()` 指向**同一个**目录时，
    ///    先发起的那次若读盘更慢，会把它的旧快照覆盖到后一次的结果上
    ///    （表现为「点了重新加载，看到的还是上一轮的内容」）。
    @ObservationIgnored
    private var loadToken = UUID()
    /// 加载失败的原因（有值 = 界面该显示错误，而不是空白）。
    var loadError: String? { library.loadError }
    /// 数据目录降级警告（有值 = 该提示用户 —— 静默降级是错的）。
    private(set) var dataDirWarning: DataDirResolution.DataDirWarning?

    var searchText: String {
        get { library.searchText }
        set { library.searchText = newValue }
    }

    /// 正在运行的游戏（id → pid）。
    ///
    /// ⚠️ **只在内存**（D50）：落盘会产生「显示在跑其实早没了」。
    var runningGames: [String: Int32] = [:]

    /// 上次启动失败的原因（id → 中文说明）。
    ///
    /// ⚠️ 失败必须**明确显示**（D36 的精神：返回结构化结果，不抛错）。
    ///    静默失败会让用户以为「点了没反应」。
    var lastLaunchFailure: [String: String] = [:]

    /// 「要不要换个 NW.js 版本试试」的建议（id → 建议）。
    ///
    /// ⚠️ 只是**建议**，不自动重启：判据、为什么不自动降级，见 `NwjsVersionAdvisor`。
    var nwjsSwitchSuggestions: [String: NwjsVersionAdvisor.Suggestion] = [:]

    /// 最近一次启动尝试（id → 启动时用的版本与时刻），用来判「刚起来就没了」。
    ///
    /// 只在内存：进程没了、游戏被删、启动器重启，这些记录都该跟着失效。
    var launchAttempts: [String: (version: String?, startedAt: Date)] = [:]

    /// 运行状态轮询任务（为什么需要轮询、为什么是 2 秒，见 `AppStore+Launch`）。
    var runningPollTask: Task<Void, Never>?

    // ⚠️ 下列状态由 `AppStore+Launch` / `+Settings` / `+LibraryActions` 写入：
    //    拆分后同模块可见，`private(set)` 无法跨文件赋值，故改用普通 `var`
    //    （界面仍按注释里写明的「只读方」使用，不要就地改）。

    /// 分类数据（P4：从 library-meta.json 读）。
    var categories: CategoryDefs { library.categories }
    var assignments: CategoryAssignments { library.assignments }

    var operationError: String?
    var engineErrors: [String: String] = [:]
    var stoppingGames: Set<String> = []
    var installTokens: [String: UUID] = [:]

    // MARK: - 派生

    typealias Group = GameLibraryState.Group
    var groups: [Group] { library.groups }
    var filteredGames: [GameRecord] { library.filteredGames }
    /// 缓存过的筛选结果 id 列表（侧边栏 `onChange` 直接比较它，不每次重绘都新建数组）。
    var filteredGameIDs: [String] { library.filteredGameIDs }

    /// 按 id 查一个游戏。
    func game(id: String) -> GameRecord? {
        library.game(id: id)
    }

    // MARK: - 加载

    /// 后台读盘的结果（目录 + 快照 + 设置），一次性回主线程赋值。
    private struct LoadPayload: Sendable {
        let directory: String
        let warning: DataDirResolution.DataDirWarning?
        let snapshot: LibrarySnapshot
        let settings: [String: JSONValue]
    }

    /// 冷启动读盘入口。默认实现就是真正读盘的那份；单测注入可控实现
    /// 来复现「先发起的加载读得慢」这种顺序（否则这条判据没法稳定触发）。
    ///
    /// ⚠️ `@ObservationIgnored`：这两个闭包只被 `load()` 读一次，不是界面状态；
    ///    进观察表只会让赋值多一次广播。
    @ObservationIgnored
    var loadSnapshot: @Sendable (String) async -> LibrarySnapshot = { dataDir in
        await LibrarySnapshotLoader.loadInBackground(dataDir: dataDir)
    }

    /// 读设置的入口，同 `loadSnapshot`。
    @ObservationIgnored
    var loadSettingsFile: @Sendable (String) async -> [String: JSONValue] = { dataDir in
        AppStore.readSettings(dataDir: dataDir)
    }

    func load(dataDirectory: String? = nil) async {
        cancelBatchMeta()
        saveSessions.values.forEach { $0.invalidate() }
        saveSessions.removeAll()
        assistanceSessions.values.forEach { $0.invalidate() }
        assistanceSessions.removeAll()
        offlineSessions.values.forEach { $0.invalidate() }
        offlineSessions.removeAll()
        isLoading = true

        // 这一轮加载的令牌：连点两次「重新加载」时，先发起的那个任务读盘更慢，
        // 它回来时不能把后一轮的状态（可能是另一个数据目录）盖回旧结果。
        let token = UUID()
        loadToken = token

        // 目录解析、三份读盘（games / library-meta / 旁挂元数据 + reconcile）与
        // 设置读取全在后台完成：库大时它们会把冷启动首帧压住。
        // 两个闭包在进后台之前取出值，不在读盘路径上再读界面属性。
        let payload = await Self.readOffMainActor(
            dataDirectory: dataDirectory,
            loadSnapshot: loadSnapshot,
            readSettings: loadSettingsFile)
        guard loadToken == token else { return }

        dataDir = payload.directory
        dataDirWarning = dataDirectory == nil ? payload.warning : nil
        metadata.reset(dataDirectory: payload.directory)

        if let reconcileError = library.apply(payload.snapshot, dataDirectory: payload.directory) {
            operationError = String(format: L("已有资料的自动分类未更新：%@"), "\(reconcileError)")
        } else {
            operationError = nil
        }

        // 启动时读取设置并应用外观，不能等到打开设置页才生效。
        applySettings(payload.settings)
        applyAppearance()

        isLoading = false
        refreshRunning()
    }

    /// 后台那一步：解析目录 → 读三份数据 + 设置。**不碰任何界面状态。**
    nonisolated private static func readOffMainActor(
        dataDirectory: String?,
        loadSnapshot: @Sendable (String) async -> LibrarySnapshot,
        readSettings: @Sendable (String) async -> [String: JSONValue]
    ) async -> LoadPayload {
        // 目录解析也是同步文件操作（要 createDirectory），一并放到后台。
        let resolved: (path: String, warning: DataDirResolution.DataDirWarning?) = await Task.detached(priority: .userInitiated) {
            if let dataDirectory { return (dataDirectory, nil) }
            let resolution = DataDir.resolve()
            return (resolution.path, resolution.warning)
        }.value

        async let snapshot = loadSnapshot(resolved.path)
        async let settings = readSettings(resolved.path)
        return LoadPayload(
            directory: resolved.path,
            warning: resolved.warning,
            snapshot: await snapshot,
            settings: await settings)
    }

    // MARK: - 协调

    func invalidateGameFeatures(id: String) {
        batchMetadata.invalidateGame(gameId: id)
        metadata.forget(gameId: id)
        saveSessions.removeValue(forKey: id)?.invalidate()
        assistanceSessions.removeValue(forKey: id)?.invalidate()
        offlineSessions.removeValue(forKey: id)?.invalidate()
    }

    func saveLibraryChange(_ operation: () throws -> Void) -> Bool {
        lastAddGameError = nil
        do { try operation(); return true }
        catch { lastAddGameError = "\(error)"; return false }
    }

    // MARK: - 添加游戏状态

    /// 添加游戏向导是否打开。
    var isAddingGame = false
    /// 上次添加失败的原因（向导里显示）。
    var lastAddGameError: String?
    /// 引擎安装状态（folder → 已装）。懒加载 + 缓存。
    var installedEngines: Set<String> = []

    // MARK: - 引擎页状态（管理动作见 `AppStore+Engines`）

    /// 引擎状态表（引擎页读它）。
    var engineEntries: [EngineStatus.Entry] = []

    /// 安装进度（folder → 进度）。没有键 = 没在装。
    var engineProgress: [String: EngineProgress] = [:]


    /// 正在跑的安装任务（取消用）。
    var installTasks: [String: Task<Void, Never>] = [:]

    // MARK: - 设置状态（读取与落盘见 `AppStore+Settings`）

    /// 当前设置（原样保存的 JSON，含未知键）。
    ///
    /// ⚠️ **必须是原始字典而不是强类型 struct**（D10 的取向）：
    ///    强类型 struct 会**静默丢掉**它不认识的键（用户从旧版带来的设置会消失）。
    var settings: [String: JSONValue] = [:]

    /// 当前界面语言（`system` 表示跟随系统）。
    var interfaceLanguage: InterfaceLanguage = .system

    /// 这个 store 是否接管**全局**界面语言。
    ///
    /// ⚠️ 快照验收和预览会临时建好几个 `AppStore`（各指向一份数据副本）。
    ///    那些临时 store 的设置是空的 → 语言会被算成「跟随系统」；
    ///    如果它们也写全局状态，就会把主窗口刚设好的语言改回去（踩过：
    ///    设置页的快照明明选了 English，分组标题却是中文）。
    var ownsInterfaceLanguage = true

    // MARK: - 编辑页状态

    /// manifest 缓存（引擎 folder → manifest）。
    var manifestCache: [String: Manifest] = [:]

    // MARK: - 删除确认（待确认记录；写入方见 `AppStore+LibraryActions`）

    /// 待确认删除的游戏（`nil` = 没有待确认的）。
    ///
    /// ⚠️ **删除必须二次确认**（除非用户在设置里关掉了 `deletionConfirmation`）。
    ///    删游戏清的是四处旁挂数据，误点的代价是「游玩历史和分类归属全丢」，
    ///    而用户当时不会想到是自己点错。
    var pendingDelete: GameRecord?

    // MARK: - 编辑请求（右键菜单用；写入方见 `AppStore+LibraryActions`）

    /// 请求进入编辑（由 `GamePane` 消费）。
    ///
    /// ⚠️ 用「请求」而不是直接设 state：`GamePane` 的 `isEditing` 是它自己的
    ///    `@State`，store 拿不到。所以 store 记一个「要编辑这个 id」，
    ///    View 那边读它并清掉。
    var editRequest: String?

    // MARK: - 批量入库与分类状态

    var isBatchAdding = false

    /// 是否在新建分类。
    var isCreatingCategory = false

    /// 待删除的分类（`nil` = 没有）。
    var pendingDeleteCategory: (id: String, name: String)?
}
