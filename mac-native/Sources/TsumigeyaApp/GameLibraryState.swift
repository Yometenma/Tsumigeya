import Foundation
import Observation
import TsumigeyaCore

/// 游戏库记录、分类和筛选的唯一状态所有者；不持有运行时或资料请求任务。
///
/// ⚠️ 侧边栏每次重绘都会读 `groups` / `filteredGames` / `game(id:)`。
///    这三样原来一个是「每次访问都全量过滤 + 排序 + 分组」的计算属性、
///    一个是线性扫描的 `first { }`；库大了之后每次绘制都在重算同一份结果。
///    所以这里维护**索引与派生缓存**：源头变了才失效，读的时候才重建。
@MainActor
@Observable
final class GameLibraryState {
    private(set) var games: [GameRecord] = [] {
        didSet { rebuildGamesIndex() }
    }
    private(set) var categories: CategoryDefs = [:] {
        didSet { invalidateDerived() }
    }
    private(set) var assignments: CategoryAssignments = [:] {
        didSet { invalidateDerived() }
    }
    private(set) var loadError: String?
    var searchText = "" {
        didSet { invalidateDerived() }
    }
    var activeCategory: String? {
        didSet { invalidateDerived() }
    }
    private var classificationOverrides: [String: JSONValue] = [:]
    var manualClassificationGameIDs: Set<String> {
        Set(classificationOverrides.compactMap { id, value in
            let state = value.objectValue ?? [:]
            return !(state["added"]?.arrayValue ?? []).isEmpty || !(state["removed"]?.arrayValue ?? []).isEmpty ? id : nil
        })
    }
    private var dataDir = ""
    private var searchMetadata: [String: GameDlsiteMeta] = [:] {
        didSet { invalidateDerived() }
    }
    var metadataByGameID: [String: GameDlsiteMeta] { searchMetadata }
    private var file: GameLibraryFile { GameLibraryFile(dataDir: dataDir) }

    // MARK: - 索引与派生缓存

    /// id → 记录。随 `games` 一起重建，`game(id:)` 从线性扫描变成查表。
    private var gamesByID: [String: GameRecord] = [:]

    /// 上次算出来的派生结果；`nil` = 还没算或已失效。
    private var cachedFilteredGames: [GameRecord]?
    private var cachedFilteredGameIDs: [String]?
    private var cachedGroups: [Group]?

    /// 分组标题里含界面文案（`未分类` / 分类显示名），缓存必须跟着界面语言一起作废。
    private var cachedGroupsLanguage: InterfaceLanguage?

    /// 派生结果实际重算的次数。只给单测用：没有这个计数，
    /// 「重绘不再重算」这条契约就没有能失败的判据（去掉缓存也照样全绿）。
    private(set) var derivedRebuildCount = 0

    /// 源头一变就作废派生结果。**不在这里重算**：
    /// 只改了个搜索词又没人读列表时，不该白算一遍。
    private func invalidateDerived() {
        cachedFilteredGames = nil
        cachedFilteredGameIDs = nil
        cachedGroups = nil
        cachedGroupsLanguage = nil
    }

    private func rebuildGamesIndex() {
        gamesByID = Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        invalidateDerived()
    }

    /// 把后台读完的快照一次性装进状态（**只在 `@MainActor` 上调**）。
    ///
    /// 冷启动的读盘在 `LibrarySnapshotLoader` 里完成，这里只做赋值：
    /// 库里几千条时，`games.json` 解码、`library-meta.json` 解析、
    /// `GameMetaStore.loadAll` 的逐条转码和 `reconcile` 的扫盘写盘
    /// 都不再落在首帧上。
    ///
    /// - Returns: `reconcile` 失败的原始错误描述（`nil` = 自动分类已更新）。
    ///   ⚠️ 这里返回**错误原文**而不是拼好的提示：那份文案 key 在 App 的 `.lproj` 里。
    @discardableResult
    func apply(_ snapshot: LibrarySnapshot, dataDirectory: String) -> String? {
        dataDir = dataDirectory
        loadError = snapshot.loadError
        games = snapshot.games
        applyMeta(
            categories: snapshot.categories,
            assignments: snapshot.assignments,
            overrides: snapshot.classificationOverrides,
            metadata: snapshot.searchMetadata)
        return snapshot.reconcileError
    }

    private func reloadRelatedData() {
        let loaded = LibraryMetaStore.load(dataDir: dataDir)
        var overrides: [String: JSONValue] = [:]
        for game in games {
            if let state = loaded.raw[game.id]?.objectValue?["classification"] {
                overrides[game.id] = state
            }
        }
        applyMeta(
            categories: loaded.meta.categories,
            assignments: loaded.meta.assignments,
            overrides: overrides,
            metadata: GameMetaStore.loadAll(dataDir: dataDir))
    }

    /// 分类、归属与旁挂元数据的唯一赋值入口（读盘路径与写回路径共用）。
    private func applyMeta(
        categories: CategoryDefs,
        assignments: CategoryAssignments,
        overrides: [String: JSONValue],
        metadata: [String: GameDlsiteMeta]
    ) {
        self.categories = categories
        self.assignments = assignments
        self.classificationOverrides = overrides
        self.searchMetadata = metadata
        if let activeCategory, categories[activeCategory] == nil { self.activeCategory = nil }
    }

    func metadataDidSave(gameId: String, meta: GameDlsiteMeta, raw: [String: JSONValue]) {
        searchMetadata[gameId] = meta
        let decoded = LibraryMetaStore.decode(raw)
        categories = decoded.categories
        assignments = decoded.assignments
        classificationOverrides[gameId] = raw[gameId]?.objectValue?["classification"]
        if let activeCategory, categories[activeCategory] == nil { self.activeCategory = nil }
    }

    func metadata(for gameId: String) -> GameDlsiteMeta? { searchMetadata[gameId] }

    /// 按 id 查一个游戏（查表，不再每次都扫整表）。
    func game(id: String) -> GameRecord? { gamesByID[id] }

    private func perform(_ operation: (GameLibraryFile) throws -> GameMap) throws {
        guard loadError == nil else { throw LibraryIntake.Failure(L("游戏库加载失败，请先处理读取错误。")) }
        let updated = try operation(file)
        games = updated.ordered
        reloadRelatedData()
    }

    func add(title: String, folder: String, engine: String, entryPath: String?) throws {
        try perform { try $0.add(title: title, folder: folder, engine: engine, entryPath: entryPath) }
    }
    func update(id: String, title: String, engine: String, gameArgs: [String: JSONValue]) throws {
        try perform { try $0.update(id: id, title: title, engine: engine, gameArgs: gameArgs) }
    }
    func addBatch(_ candidates: [LibraryIntake.Candidate]) throws {
        try perform { try $0.addBatch(candidates) }
    }
    func relocate(_ expected: GameRecord, folder: String) throws {
        try perform { try $0.relocate(expected, folder: folder) }
    }
    func setSaveDirectory(gameID: String, path: String?) throws {
        try perform { try $0.setSaveDirectory(gameID: gameID, path: path) }
    }
    func remove(_ expected: GameRecord) -> GameLibraryFile.RemovalReport {
        let report = file.remove(expected)
        if let map = report.map { games = map.ordered }
        // 即使只完成了关联数据清理，内存也必须反映已经保存的范围。
        reloadRelatedData()
        return report
    }
    func changeClassification(_ change: LibraryClassification.Change) throws {
        _ = try LibraryClassification.change(change, dataDir: dataDir)
        reloadRelatedData()
    }
    /// 一个分组（分类名 + 该组游戏）。
    struct Group: Identifiable {
        let id: String
        let title: String
        let games: [GameRecord]
    }

    /// 按分类分组的游戏列表。
    ///
    /// ⚠️ 三条必须守住的语义：
    ///  ① **多归属**：一个游戏可以出现在**多个**分组里（与标签一致）
    ///  ② **未归类放最后**，且**不能藏起来**（藏了用户以为游戏丢了）
    ///  ③ 搜索/筛选后为空的组**不显示**（否则一堆空标题）
    ///
    /// 结果缓存在 `cachedGroups`，只随源头（含界面语言）失效 —— 侧边栏重绘不再重算分组。
    var groups: [Group] {
        let language = InterfaceLanguageStore.shared.language
        if let cachedGroups, cachedGroupsLanguage == language { return cachedGroups }
        let computed = computeGroups()
        cachedGroups = computed
        cachedGroupsLanguage = language
        return computed
    }

    private func computeGroups() -> [Group] {
        derivedRebuildCount += 1
        let filtered = filteredGames

        // 分类顺序（按 order，相同 order 按 id —— 保证稳定）
        let ordered = Categories.ordered(categories)

        var result: [Group] = []

        for (catId, def) in ordered {
            let inCat = filtered.filter { game in
                (assignments[game.id] ?? []).contains(catId)
            }
            if inCat.isEmpty { continue }
            result.append(Group(id: catId, title: def.displayName, games: inCat))
        }

        // 未归类的：**没在任何分类里**的游戏
        //
        // ⚠️ 判据是「没有归属记录」而不是「不在任何已显示的分组里」——
        //    否则「被搜索过滤掉的归类游戏」会被误算进未分类。
        let unassigned = filtered.filter { game in
            let ids = assignments[game.id] ?? []
            // 完全没归属，或归属的分类都不存在（悬空引用）
            return ids.isEmpty || ids.allSatisfy { categories[$0] == nil }
        }
        if !unassigned.isEmpty {
            result.append(Group(id: "__unassigned", title: L("未分类"), games: unassigned))
        }

        // 如果既没分类也没未归类（比如全都归到已过滤掉的分类里）→ 兜底显示全部
        if result.isEmpty && !filtered.isEmpty {
            result.append(Group(id: "__all", title: L("全部"), games: filtered))
        }
        return result
    }

    /// 库页要显示的游戏（过滤后）。
    ///
    /// ⚠️ 判据**不要**写在 View 里（踩过：画错不报错，只能靠单测钉）。
    var filteredGames: [GameRecord] {
        if let cachedFilteredGames { return cachedFilteredGames }
        derivedRebuildCount += 1
        var result = LibraryFilter.apply(
            games: games,
            searchText: searchText,
            onlyUnbound: false,
            hasBinding: { !($0.gameArgs?.isEmpty ?? true) },
            metadata: { self.searchMetadata[$0.id]?.work }
        )
        if let activeCategory {
            result = result.filter { game in
                (assignments[game.id] ?? []).contains(activeCategory)
            }
        }
        cachedFilteredGames = result
        return result
    }

    /// 过滤结果的 id 列表（侧边栏 `onChange` 的判据）。
    ///
    /// ⚠️ 不要在 View 里写 `store.filteredGames.map(\.id)`：那是**每次重绘**都新建
    ///    一个 `[String]`，再拿去做等值比较 —— 一次绘制 O(n) 分配 + O(n) 比较。
    ///    这里跟着 `cachedFilteredGames` 一起缓存，重绘只是读一个数组。
    var filteredGameIDs: [String] {
        if let cachedFilteredGameIDs { return cachedFilteredGameIDs }
        let ids = filteredGames.map(\.id)
        cachedFilteredGameIDs = ids
        return ids
    }
}
