import Foundation
import Observation
import TsumigeyaCore

/// 存档界面只负责交互；会话统一维护列表、结果及操作前的安全检查。
@MainActor
@Observable
final class SaveSession {
    let id = UUID()
    private(set) var game: GameRecord
    private weak var store: AppStore?
    private var valid = true
    private(set) var listing: SaveListing?
    private(set) var isWorking = false
    private(set) var message: (text: String, isError: Bool)?
    /// 最近一次导出的存档压缩包路径（用于在访达中直接定位）。
    private(set) var lastExportedArchivePath: String?

    init(game: GameRecord, store: AppStore) {
        self.game = game
        self.store = store
    }

    var overridePath: String? { game.saveDirectoryOverride }
    var canExport: Bool { listing?.dir != nil && listing?.hasSaves == true }

    private var winePrefix: String? {
        guard WineRuntime.canonicalEngine(game.gameEngine) == "wine",
              let store, !store.dataDir.isEmpty else { return nil }
        return store.winePrefixPath(for: game)
    }

    func invalidate() { valid = false }

    private var isCurrent: Bool { valid && store?.game(id: game.id) == game }

    func reload() {
        guard isCurrent else { return }
        listing = SaveStore.list(
            gamePath: game.gamePath, engine: game.gameEngine,
            overrideDirectory: overridePath,
            winePrefix: winePrefix, gameTitle: game.gameTitle)
    }

    func reportCopiedPath() {
        lastExportedArchivePath = nil
        message = (L("已复制存档目录路径。"), false)
    }

    /// 文件选择窗口会让出事件循环，返回后必须重新核对游戏身份及运行状态。
    private func allowMutation() -> Bool {
        guard isCurrent else {
            message = (L("游戏已移除或发生变化，请重新打开存档页。"), true)
            return false
        }
        guard let store else { return false }
        guard !isWorking else { return false }
        store.refreshRunning()
        guard store.runningGames[game.id] == nil else {
            message = (L("游戏正在运行，先关掉它再操作存档。"), true)
            return false
        }
        if WineRuntime.canonicalEngine(game.gameEngine) == "wine" {
            if store.isWineContainerBusy(gameID: game.id)
                || (winePrefix.map { WinePrefixManager.isPrefixServerRunning(prefix: $0) } ?? false) {
                message = (L("Windows 容器或 wineserver 仍在运行，请等待完全退出后再操作存档。"), true)
                return false
            }
        }
        return true
    }

    func setDirectory(_ path: String?) {
        guard allowMutation(), let store else { return }
        lastExportedArchivePath = nil
        guard store.setSaveDirectoryOverride(gameId: game.id, path: path),
              let updated = store.game(id: game.id) else {
            message = (store.lastAddGameError ?? L("保存存档目录失败。"), true)
            return
        }
        game = updated
        message = (path == nil ? L("已恢复自动探测。") : L("已指定存档目录。"), false)
        reload()
    }

    func exportArchive(outputDirectory: String) {
        guard allowMutation() else { return }
        isWorking = true
        message = nil
        lastExportedArchivePath = nil
        defer { isWorking = false }
        let result = SaveArchiveIO.export(
            gamePath: game.gamePath, engine: game.gameEngine,
            gameTitle: game.gameTitle, outputDir: outputDirectory,
            isRunning: false, overrideDirectory: overridePath,
            winePrefix: winePrefix)
        switch result {
        case .success(let exported):
            lastExportedArchivePath = exported.archivePath
            message = (String(format: L("已导出 %@ 个文件 → %@"), "\(exported.fileCount)", "\(exported.archivePath)"), false)
        case .failure(let error):
            message = (error.message, true)
        }
    }

    func importArchive(at url: URL) {
        guard allowMutation() else { return }
        isWorking = true
        message = nil
        lastExportedArchivePath = nil
        defer { isWorking = false }
        let result = SaveArchiveIO.importArchive(
            archivePath: url.path, gamePath: game.gamePath, engine: game.gameEngine,
            overrideDirectory: overridePath,
            winePrefix: winePrefix, gameTitle: game.gameTitle, isRunning: false)
        switch result {
        case .success(let imported):
            let backupNote = imported.backups.isEmpty
                ? "" : String(format: L("（%@ 个原文件已备份为 .tsumigeya-bak）"), "\(imported.backups.count)")
            message = (String(format: L("已恢复 %@ 个文件%@"), "\(imported.files.count)", "\(backupNote)"), false)
            reload()
        case .failure(let error):
            message = (error.message, true)
        }
    }
}
