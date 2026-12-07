import Foundation
import Observation
import SwiftUI
import TsumigeyaCore

@MainActor
@Observable
final class IOSAppStore {

    // MARK: - 游戏库状态

    private(set) var dataDir: String = ""
    private(set) var dataDirWarning: DataDirResolution.DataDirWarning?
    private(set) var isLoading = true
    private(set) var loadError: String?

    var games: [GameRecord] = []
    var categories: CategoryDefs = [:]
    var assignments: CategoryAssignments = [:]
    var metadataByGameID: [String: GameDlsiteMeta] = [:]
    var playStats: [String: PlayStatsRecord] = [:]

    var searchText = ""
    var activeCategory: String?
    var useGridLayout = true
    var selectedGameID: String?

    var statusBanner: String?
    var errorBanner: String?
    var isImporting = false

    // MARK: - 运行器状态

    struct ActivePlaySession: Identifiable {
        let id = UUID()
        let game: GameRecord
        let mode: IOSPlayMode
        let startedAt: Date
    }

    var activeSession: ActivePlaySession?

    // MARK: - 运行时状态

    var isEasyRPGInstalled = false
    var isDownloadingEasyRPG = false
    var easyRPGDownloadProgress: Double = 0

    // MARK: - 元数据与翻译设置

    var interfaceLanguage: InterfaceLanguage = .system
    var metadataPreferredLanguage: MetadataLanguage = .simplifiedChinese
    var metadataFallbackLanguage: MetadataLanguage = .japanese

    var translationEndpoint = "https://api.openai.com/v1/chat/completions"
    var translationModel = "gpt-4o-mini"
    var translationTargetLanguage = "简体中文"
    var translationBackend: TranslationBackend = .ai

    var metadataAIEndpoint = "https://api.openai.com/v1/chat/completions"
    var metadataAIModel = "gpt-4o-mini"

    // MARK: - 批量元数据状态

    var isBatchRunning = false
    var batchProgressText = ""
    var batchCompleted = 0
    var batchTotal = 0

    // MARK: - 内部服务与并发令牌

    @ObservationIgnored private var loadToken = UUID()
    @ObservationIgnored var dlsiteService: DLsiteService?
    @ObservationIgnored let nativeMetadataService = NativeMetadataService()

    var filteredGames: [GameRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return games.filter { game in
            if let activeCategory {
                let assigned = assignments[game.id] ?? []
                if !assigned.contains(activeCategory) { return false }
            }
            guard !query.isEmpty else { return true }
            if game.gameTitle.lowercased().contains(query) { return true }
            if let meta = metadataByGameID[game.id]?.work {
                if (meta.title ?? "").lowercased().contains(query) { return true }
                if (meta.circle ?? "").lowercased().contains(query) { return true }
                if meta.rj.lowercased().contains(query) { return true }
                if meta.tags.contains(where: { $0.lowercased().contains(query) }) { return true }
            }
            return false
        }
    }

    func game(id: String) -> GameRecord? {
        games.first { $0.id == id }
    }

    func metadata(for gameID: String) -> GameDlsiteMeta? {
        metadataByGameID[gameID]
    }

    func playMode(for game: GameRecord) -> IOSPlayMode {
        IOSRuntimeRegistry.resolvePlayMode(for: game)
    }

    func isGameRunning(_ gameID: String) -> Bool {
        activeSession?.game.id == gameID
    }

    // MARK: - 初始化加载

    func bootstrap() async {
        let resolution = DataDir.resolve()
        dataDir = resolution.path
        dataDirWarning = resolution.warning
        dlsiteService = DLsiteService(dataDir: resolution.path)
        GameImportService.rebaseLibrarySandboxPathsIfNeeded(dataDir: resolution.path)
        loadSettings()
        await reloadLibrary()
        await refreshRuntimeStatuses()
    }

    func reloadLibrary() async {
        guard !dataDir.isEmpty else { return }
        let token = UUID()
        loadToken = token
        isLoading = true

        let dir = dataDir
        let snapshot = await LibrarySnapshotLoader.loadInBackground(dataDir: dir)
        guard loadToken == token else { return }

        games = snapshot.games
        loadError = snapshot.loadError
        categories = snapshot.categories
        assignments = snapshot.assignments
        metadataByGameID = snapshot.searchMetadata
        playStats = snapshot.playStats
        isLoading = false
        if let activeCategory, categories[activeCategory] == nil {
            self.activeCategory = nil
        }
        if let selectedGameID, game(id: selectedGameID) == nil {
            self.selectedGameID = nil
        }
    }

    func refreshRuntimeStatuses() async {
        guard !dataDir.isEmpty else { return }
        isEasyRPGInstalled = await EasyRPGWebRuntimeManager.shared.isInstalled(dataDir: dataDir)
    }
}
