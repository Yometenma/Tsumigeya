import Foundation
import TsumigeyaCore

extension IOSAppStore {

    func importGame(from url: URL) async {
        guard !dataDir.isEmpty else { return }
        isImporting = true
        errorBanner = nil
        defer { isImporting = false }

        do {
            let candidate = try await GameImportService.importItem(from: url)
            let file = GameLibraryFile(dataDir: dataDir)
            _ = try file.add(title: candidate.title, folder: candidate.folder, engine: candidate.engine)
            await reloadLibrary()
            statusBanner = L("已导入：%@", candidate.title)
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    func scanSandboxGamesFolder() async {
        guard !dataDir.isEmpty else { return }
        isImporting = true
        errorBanner = nil
        defer { isImporting = false }

        do {
            let file = GameLibraryFile(dataDir: dataDir)
            let existing = try file.read()
            let candidates = await GameImportService.scanDocumentsGames(existing: existing)
            guard !candidates.isEmpty else {
                statusBanner = L("Documents/Games 中没有新的未入库游戏目录。")
                return
            }
            var addedCount = 0
            for candidate in candidates {
                if (try? file.add(title: candidate.title, folder: candidate.folder, engine: candidate.engine)) != nil {
                    addedCount += 1
                }
            }
            await reloadLibrary()
            statusBanner = L("已从「文件」目录扫描导入 %lld 款游戏。", addedCount)
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    func updateGame(id: String, title: String, engine: String, gameArgs: [String: JSONValue]) async {
        guard !dataDir.isEmpty else { return }
        do {
            let file = GameLibraryFile(dataDir: dataDir)
            _ = try file.update(id: id, title: title, engine: engine, gameArgs: gameArgs)
            await reloadLibrary()
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    func deleteGame(_ game: GameRecord, deleteSandboxFiles: Bool) async {
        guard !dataDir.isEmpty else { return }
        guard !isGameRunning(game.id) else {
            errorBanner = L("请先关闭正在运行的游戏再删除。")
            return
        }

        let file = GameLibraryFile(dataDir: dataDir)
        let report = file.remove(game)
        if let err = report.message {
            errorBanner = err
            return
        }

        if deleteSandboxFiles {
            let folder = URL(fileURLWithPath: DetectPath.gameDirForFiles(game.gamePath)).standardizedFileURL
            let sandboxRoot = GameImportService.gamesRootDirectory.standardizedFileURL.path
            if folder.path.hasPrefix(sandboxRoot + "/") {
                try? FileManager.default.removeItem(at: folder)
            }
        }

        await reloadLibrary()
        statusBanner = L("已移除：%@", game.gameTitle)
    }

    // MARK: - 分类管理

    func createCategory(name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !dataDir.isEmpty else { return }
        let loaded = LibraryMetaStore.load(dataDir: dataDir)
        guard let created = Categories.create(loaded.meta.categories, name: trimmed) else {
            errorBanner = L("分类名称无效或已存在。")
            return
        }
        let next = LibraryMeta(categories: created.defs, assignments: loaded.meta.assignments)
        if let err = LibraryMetaStore.saveCategories(next, dataDir: dataDir, raw: loaded.raw) {
            errorBanner = err
            return
        }
        await reloadLibrary()
    }

    func renameCategory(id: String, to newName: String) async {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !dataDir.isEmpty else { return }
        let loaded = LibraryMetaStore.load(dataDir: dataDir)
        guard let renamed = Categories.rename(loaded.meta.categories, id: id, newName: trimmed) else {
            errorBanner = L("分类名称无效或已存在。")
            return
        }
        let next = LibraryMeta(categories: renamed, assignments: loaded.meta.assignments)
        if let err = LibraryMetaStore.saveCategories(next, dataDir: dataDir, raw: loaded.raw) {
            errorBanner = err
            return
        }
        await reloadLibrary()
    }

    func deleteCategory(id: String) async {
        guard !dataDir.isEmpty else { return }
        let loaded = LibraryMetaStore.load(dataDir: dataDir)
        let removed = Categories.remove(loaded.meta.categories, assignments: loaded.meta.assignments, id: id)
        let next = LibraryMeta(categories: removed.defs, assignments: removed.assignments)
        if let err = LibraryMetaStore.saveCategories(next, dataDir: dataDir, raw: loaded.raw) {
            errorBanner = err
            return
        }
        if activeCategory == id { activeCategory = nil }
        await reloadLibrary()
    }

    func setCategoryMembership(gameID: String, categoryID: String, member: Bool) async {
        guard !dataDir.isEmpty else { return }
        let loaded = LibraryMetaStore.load(dataDir: dataDir)
        let updated = Categories.setMembership(loaded.meta.assignments, gameId: gameID, categoryId: categoryID, member: member)
        let next = LibraryMeta(categories: loaded.meta.categories, assignments: updated)
        if let err = LibraryMetaStore.saveCategories(next, dataDir: dataDir, raw: loaded.raw) {
            errorBanner = err
            return
        }
        await reloadLibrary()
    }
}
