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
    var userNotes: [String: GameUserNote] = [:]

    enum LibrarySortMode: String, CaseIterable, Identifiable {
        case defaultOrder
        case recentPlayed
        case title

        var id: String { rawValue }

        var title: String {
            switch self {
            case .defaultOrder: return L("默认顺序")
            case .recentPlayed: return L("最近游玩")
            case .title: return L("按标题")
            }
        }
    }

    var searchText = ""
    var activeCategory: String?
    var useGridLayout = true
    var sortMode: LibrarySortMode = .defaultOrder
    var onlyShowLaunchable = false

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

    var isRenPyWebInstalled = false
    var isDownloadingRenPyWeb = false
    var renPyWebDownloadProgress: Double = 0

    var installedGodotWebSlots: Set<GodotWebRuntimeSlot> = []
    var downloadingGodotWebSlot: GodotWebRuntimeSlot?
    var godotWebDownloadProgress: Double = 0

    var isRuffleWebInstalled = false
    var isDownloadingRuffleWeb = false
    var ruffleWebDownloadProgress: Double = 0

    func isGodotWebInstalled(_ slot: GodotWebRuntimeSlot) -> Bool {
        installedGodotWebSlots.contains(slot)
    }

    // MARK: - 元数据与翻译设置

    var interfaceLanguage: InterfaceLanguage = .system
    var metadataPreferredLanguage: MetadataLanguage = .simplifiedChinese
    var metadataFallbackLanguage: MetadataLanguage = .japanese

    var translationEndpoint = "https://api.openai.com/v1/chat/completions"
    var translationModel = "gpt-4o-mini"
    var translationTargetLanguage = "简体中文"
    var translationBackend: TranslationBackend = .ai

    // MARK: - 批量元数据状态

    var isBatchRunning = false
    var batchProgressText = ""
    var batchCompleted = 0
    var batchTotal = 0

    // MARK: - 应用更新检查

    var isCheckingUpdate = false
    var appUpdateStatus: AppUpdateStatus?
    var appUpdateError: String?

    // MARK: - 内部服务与并发令牌

    @ObservationIgnored private var loadToken = UUID()
    @ObservationIgnored var dlsiteService: DLsiteService?
    @ObservationIgnored let nativeMetadataService = NativeMetadataService()

    var filteredGames: [GameRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matched = games.filter { game in
            if onlyShowLaunchable && !playMode(for: game).isLaunchable {
                return false
            }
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

        switch sortMode {
        case .defaultOrder:
            return matched
        case .recentPlayed:
            return matched.sorted { lhs, rhs in
                let lDate = playStats[lhs.id]?.lastPlayedAt ?? ""
                let rDate = playStats[rhs.id]?.lastPlayedAt ?? ""
                if lDate != rDate { return lDate > rDate }
                let lSec = playStats[lhs.id]?.totalSeconds ?? 0
                let rSec = playStats[rhs.id]?.totalSeconds ?? 0
                if lSec != rSec { return lSec > rSec }
                return displayTitle(for: lhs).localizedCaseInsensitiveCompare(displayTitle(for: rhs)) == .orderedAscending
            }
        case .title:
            return matched.sorted {
                displayTitle(for: $0).localizedCaseInsensitiveCompare(displayTitle(for: $1)) == .orderedAscending
            }
        }
    }

    var recentPlayableGames: [GameRecord] {
        games
            .filter { game in
                guard playMode(for: game).isLaunchable else { return false }
                let stats = playStats[game.id]
                return (stats?.lastPlayedAt?.isEmpty == false) || (stats?.totalSeconds ?? 0) > 0
            }
            .sorted { lhs, rhs in
                let lDate = playStats[lhs.id]?.lastPlayedAt ?? ""
                let rDate = playStats[rhs.id]?.lastPlayedAt ?? ""
                if lDate != rDate { return lDate > rDate }
                return (playStats[lhs.id]?.totalSeconds ?? 0) > (playStats[rhs.id]?.totalSeconds ?? 0)
            }
            .prefix(6)
            .map { $0 }
    }

    func displayTitle(for game: GameRecord) -> String {
        if let title = metadataByGameID[game.id]?.work.title, !title.isEmpty {
            return title
        }
        return game.gameTitle
    }

    func gameCount(inCategory categoryID: String) -> Int {
        games.filter { (assignments[$0.id] ?? []).contains(categoryID) }.count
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

    func gameCount(forCanonicalEngines engineIDs: Set<String>) -> Int {
        games.filter { engineIDs.contains(WineRuntime.canonicalEngine($0.gameEngine)) }.count
    }

    var launchableGameCount: Int {
        games.filter { playMode(for: $0).isLaunchable }.count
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
        userNotes = GameUserNotesStore.loadAll(dataDir: dataDir)
        if let activeCategory, categories[activeCategory] == nil {
            self.activeCategory = nil
        }
    }

    func saveUserNote(_ note: GameUserNote, for gameID: String) {
        guard !dataDir.isEmpty else { return }
        if GameUserNotesStore.save(gameID: gameID, entry: note, dataDir: dataDir) {
            if note.isEmpty {
                userNotes.removeValue(forKey: gameID)
            } else {
                userNotes[gameID] = note
            }
        }
    }

    func refreshRuntimeStatuses() async {
        guard !dataDir.isEmpty else { return }
        isEasyRPGInstalled = await EasyRPGWebRuntimeManager.shared.isInstalled(dataDir: dataDir)
        isRenPyWebInstalled = await RenPyWebRuntimeManager.shared.isInstalled(dataDir: dataDir)
        isRuffleWebInstalled = await RuffleWebRuntimeManager.shared.isInstalled(dataDir: dataDir)
        var godotSlots: Set<GodotWebRuntimeSlot> = []
        for slot in GodotWebRuntimeSlot.allCases {
            if await GodotWebRuntimeManager.shared.isInstalled(slot: slot, dataDir: dataDir) {
                godotSlots.insert(slot)
            }
        }
        installedGodotWebSlots = godotSlots
    }
}
