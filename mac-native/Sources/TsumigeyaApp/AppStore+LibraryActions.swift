// 游戏库的写操作入口：添加、编辑、删除、重定位、批量入库与分类增删改。
//
// 拆分自 `AppStore.swift`（纯搬运，行为不变）：这一组都经 `GameLibraryState`
// 落盘，失败原因统一写回界面读的那几个状态。
import Foundation
import AppKit
import TsumigeyaCore

@MainActor
extension AppStore {

    // MARK: - 添加游戏向导

    /// 打开 / 关闭添加向导；可附带拖入的初始目录或文件路径。
    func openAddGame(initialPath: String? = nil) {
        lastAddGameError = nil
        pendingDropPath = initialPath
        isAddingGame = true
    }

    func closeAddGame() {
        isAddingGame = false
        pendingDropPath = nil
    }

    func openBatchImport(folder: String? = nil) {
        pendingBatchScanFolder = folder
        isBatchAdding = true
    }

    func toggleCoverBlur() {
        isCoverBlurEnabled.toggle()
        showToast(
            isCoverBlurEnabled ? L("已开启封面模糊") : L("已关闭封面模糊"),
            systemImage: isCoverBlurEnabled ? "eye.slash.fill" : "eye"
        )
    }

    /// 持久化由游戏库负责；AppStore 只协调请求、会话和界面反馈。
    func addGame(title: String, folder: String, engine: String, entryPath: String? = nil) -> Bool {
        let beforeIDs = Set(games.map(\.id))
        let ok = saveLibraryChange { try library.add(title: title, folder: folder, engine: engine, entryPath: entryPath) }
        if ok {
            lastAddedGameID = games.first { !beforeIDs.contains($0.id) }?.id
            showToast(String(format: L("已添加「%@」"), title))
        }
        return ok
    }

    func consumeLastAddedGameID() -> String? {
        let id = lastAddedGameID
        lastAddedGameID = nil
        return id
    }

    func deleteGame(id: String) {
        operationError = nil
        refreshRunning()
        guard runningGames[id] == nil else {
            operationError = L("游戏仍在运行，请先停止游戏再移除。")
            return
        }
        guard let expected = game(id: id) else { return }
        // 先撤销旧请求和会话；即使之后只完成部分清理，也不能让旧任务把数据写回来。
        invalidateGameFeatures(id: id)
        let report = library.remove(expected)
        operationError = report.message
        if report.map != nil {
            lastLaunchFailure.removeValue(forKey: id)
            playStats.removeValue(forKey: id)
            playSessionStarts.removeValue(forKey: id)
        }
    }

    /// 目录修改不移动文件；运行状态由应用层检查。
    func setSaveDirectoryOverride(gameId: String, path: String?) -> Bool {
        lastAddGameError = nil
        refreshRunning()
        guard runningGames[gameId] == nil else {
            lastAddGameError = L("游戏运行中，不能更改存档目录。"); return false
        }
        return saveLibraryChange { try library.setSaveDirectory(gameID: gameId, path: path) }
    }

    func updateGame(id: String, title: String, engine: String, gameArgs: [String: JSONValue]) -> Bool {
        guard saveLibraryChange({ try library.update(id: id, title: title, engine: engine, gameArgs: gameArgs) }) else { return false }
        invalidateGameFeatures(id: id)
        manifestCache.removeAll()
        return true
    }

    func setCategoryMembership(gameId: String, categoryId: String, member: Bool, silent: Bool = false) {
        guard game(id: gameId) != nil else { operationError = L("游戏已移除。"); return }
        if changeClassification(.membership(gameID: gameId, categoryID: categoryId, member: member)), !silent {
            let name = categories[categoryId]?.displayName ?? categoryId
            showToast(String(format: member ? L("已归入「%@」") : L("已移出「%@」"), name))
        }
    }

    func restoreAutomaticClassification(gameId: String) {
        guard game(id: gameId) != nil else { operationError = L("游戏已移除。"); return }
        _ = changeClassification(.restoreAutomatic(gameID: gameId))
    }

    // MARK: - 删除确认（P5 补齐）

    /// 待确认删除的游戏（`nil` = 没有待确认的）。
    ///
    /// 删除必须二次确认，除非设置里关掉了 `deletionConfirmation`：删游戏清四处旁挂数据，误点代价是游玩历史与分类归属全丢。
    /// 请求删除（先弹确认）。
    func confirmDelete(game: GameRecord) {
        // 设置里关掉了确认 → 直接删（那是用户明确要的）
        if !settingBool(.deletionConfirmation) {
            deleteGame(id: game.id)
            return
        }
        pendingDelete = game
    }

    /// 确认删除。
    func confirmPendingDelete() {
        guard let game = pendingDelete else { return }
        pendingDelete = nil
        deleteGame(id: game.id)
    }

    func cancelPendingDelete() {
        pendingDelete = nil
    }

    /// 在访达中显示游戏目录。
    ///
    /// 用游戏的目录而不是 `gamePath`（后者是 `…/Game.exe` 这种文件），用户想看到的是文件夹。
    func revealInFinder(game: GameRecord) {
        let dir = DetectPath.gameDirForFiles(game.gamePath)
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: dir)
    }

    // MARK: - 编辑请求（右键菜单用）

    /// 请求进入编辑（由 `GamePane` 消费）。
    ///
    /// 用「请求」而不是直接设 state：`GamePane` 的 `isEditing` 是它自己的 `@State`，
    /// store 记一个「要编辑这个 id」，View 读它并清掉。
    func requestEdit(gameId: String) {
        editRequest = gameId
    }

    func consumeEditRequest() -> String? {
        let id = editRequest
        editRequest = nil
        return id
    }

    // MARK: - 批量入库与路径重新定位

    func scanGames(folder: String) async throws -> LibraryIntake.Scan {
        let worker = Task.detached(priority: .userInitiated) {
            try LibraryIntake.scan(root: folder, cancelled: { Task.isCancelled })
        }
        var result = try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: { worker.cancel() }

        // 「自动识别未装引擎的游戏」关掉时，不把引擎还没装好的目录列进候选。
        //
        // 识别本身与「有没有装」无关（`EngineRegistry.detect` 只认目录特征）。这个开关管的是批量入库愿不愿意
        // 收这些游戏：关掉 = 只收现在就能启动的。被滤掉的数量要告诉用户，不能让人以为扫描漏了。
        if !settingBool(.nonInstalledAutodetect) {
            refreshInstalledEngines()
            let before = result.candidates.count
            result.candidates = result.candidates.filter { isEngineInstalled($0.engine) }
            result.skippedUninstalled = before - result.candidates.count
        }
        return result
    }

    func intakeConflict(_ candidate: LibraryIntake.Candidate) -> String? {
        if let id = LibraryIntake.duplicateFolder(candidate.folder, in: GameMap(games: Dictionary(
            uniqueKeysWithValues: games.map { ($0.id, $0) }))) {
            let label = game(id: id).map { displayTitle(for: $0) } ?? id
            return String(format: L("此目录已入库（%@）"), "\(label)")
        }
        return nil
    }

    func inspectGameFolder(_ folder: String) throws -> LibraryIntake.Candidate {
        guard let result = try LibraryIntake.inspectFolder(folder) else {
            throw LibraryIntake.Failure(L("未识别出游戏引擎，请选择包含游戏资源的目录。"))
        }
        return result
    }

    func addBatch(_ candidates: [LibraryIntake.Candidate]) -> Bool {
        lastAddGameError = nil
        return saveLibraryChange { try library.addBatch(candidates) }
    }

    func relocateGame(_ expected: GameRecord, folder: String) -> Bool {
        lastAddGameError = nil
        refreshRunning()
        guard runningGames[expected.id] == nil else {
            lastAddGameError = L("游戏运行中，不能更改路径。"); return false
        }
        guard saveLibraryChange({ try library.relocate(expected, folder: folder) }) else { return false }
        invalidateGameFeatures(id: expected.id)
        lastLaunchFailure.removeValue(forKey: expected.id)
        showToast(L("已更新游戏目录"))
        return true
    }

    // MARK: - 分类操作
    /// 当前筛选的分类（`nil` = 全部）。
    var activeCategory: String? {
        get { library.activeCategory }
        set { library.activeCategory = newValue }
    }

    func beginCreateCategory() {
        isCreatingCategory = true
    }

    func closeCreateCategory() {
        isCreatingCategory = false
    }

    func beginRenameCategory(id: String, name: String) {
        pendingRenameCategory = (id, name)
    }

    func closeRenameCategory() {
        pendingRenameCategory = nil
    }

    func confirmDeleteCategory(id: String, name: String) {
        pendingDeleteCategory = (id, name)
    }

    func cancelDeleteCategory() {
        pendingDeleteCategory = nil
    }

    func confirmPendingDeleteCategory() {
        guard let pair = pendingDeleteCategory else { return }
        pendingDeleteCategory = nil
        deleteCategory(id: pair.id)
        // 删的正好是当前筛选项时要回到「全部」，否则列表会空。
        if categories[pair.id] == nil && activeCategory == pair.id { activeCategory = nil }
    }

    private func changeClassification(_ change: LibraryClassification.Change) -> Bool {
        operationError = nil
        do { try library.changeClassification(change); return true }
        catch { operationError = "\(error)"; return false }
    }

    func createCategory(name: String) -> Bool {
        let ok = changeClassification(.create(name: name, gameIDs: games.map(\.id)))
        if ok { showToast(String(format: L("已新建分类「%@」"), name.trimmingCharacters(in: .whitespacesAndNewlines))) }
        return ok
    }

    func renameCategory(id: String, newName: String) -> Bool {
        let ok = changeClassification(.rename(id: id, name: newName))
        if ok { showToast(L("已重命名分类")) }
        return ok
    }

    func deleteCategory(id: String) {
        _ = changeClassification(.delete(id: id))
    }
}
