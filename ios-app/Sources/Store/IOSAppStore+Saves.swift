import Foundation
import TsumigeyaCore

extension IOSAppStore {

    func listSaves(for game: GameRecord) -> SaveListing {
        SaveStore.list(
            gamePath: game.gamePath,
            engine: game.gameEngine,
            overrideDirectory: game.saveDirectoryOverride,
            gameTitle: game.gameTitle)
    }

    func exportSaveArchive(for game: GameRecord) async throws -> URL {
        guard !isGameRunning(game.id) else {
            throw SaveArchiveError.blocked(.running)
        }
        let tempOutDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-export-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempOutDir, withIntermediateDirectories: true)

        let result = await Task.detached(priority: .userInitiated) {
            SaveArchiveIO.export(
                gamePath: game.gamePath,
                engine: game.gameEngine,
                gameTitle: game.gameTitle,
                outputDir: tempOutDir.path,
                isRunning: false,
                overrideDirectory: game.saveDirectoryOverride)
        }.value

        switch result {
        case .success(let exported):
            return URL(fileURLWithPath: exported.archivePath)
        case .failure(let error):
            throw error
        }
    }

    func importSaveArchive(from archiveURL: URL, for game: GameRecord) async throws -> SaveArchiveIO.ImportResult {
        guard !isGameRunning(game.id) else {
            throw SaveArchiveError.blocked(.running)
        }
        let result = await Task.detached(priority: .userInitiated) { () -> Result<SaveArchiveIO.ImportResult, SaveArchiveError> in
            let scoped = archiveURL.startAccessingSecurityScopedResource()
            defer { if scoped { archiveURL.stopAccessingSecurityScopedResource() } }
            return SaveArchiveIO.importArchive(
                archivePath: archiveURL.path,
                gamePath: game.gamePath,
                engine: game.gameEngine,
                overrideDirectory: game.saveDirectoryOverride,
                gameTitle: game.gameTitle,
                isRunning: false)
        }.value

        switch result {
        case .success(let imported):
            statusBanner = L("已导入 %lld 个存档文件。", imported.files.count)
            return imported
        case .failure(let error):
            throw error
        }
    }
}
