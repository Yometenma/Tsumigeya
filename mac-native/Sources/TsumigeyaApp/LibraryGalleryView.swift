import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TsumigeyaCore

/// 侧边导航选中的游戏库筛选范围。
enum LibraryScope: Hashable {
    case all
    case running
    case unlinked
    case unassigned
    case category(String)
}

enum LibrarySortOrder: String, CaseIterable, Identifiable {
    case defaultOrder
    case recentlyPlayed
    case title
    case releaseDate
    case engine

    var id: String { rawValue }
    var title: String {
        switch self {
        case .defaultOrder: return L("默认顺序")
        case .recentlyPlayed: return L("最近游玩")
        case .title: return L("名称")
        case .releaseDate: return L("发售日期")
        case .engine: return L("引擎")
        }
    }
}

enum LibraryDisplayMode: String, CaseIterable, Identifiable {
    case grid
    case list
    var id: String { rawValue }
}

/// 书架网格 / 列表的键盘方向键索引计算（纯函数，便于单测）。
enum LibraryGalleryNavigation {
    enum Direction { case up, down, left, right }

    static func nextIndex(current: Int?, direction: Direction, count: Int, columns: Int) -> Int? {
        guard count > 0 else { return nil }
        let cols = max(1, columns)
        guard let current, (0..<count).contains(current) else {
            switch direction {
            case .down, .right: return 0
            case .up, .left: return count - 1
            }
        }
        switch direction {
        case .left: return max(0, current - 1)
        case .right: return min(count - 1, current + 1)
        case .up: return max(0, current - cols)
        case .down: return min(count - 1, current + cols)
        }
    }
}

/// 主内容区：4:3 封面书架与列表视图，支持悬停快启、排序、隐私模糊、右键菜单与拖拽入库。
struct LibraryGalleryView: View {
    @Environment(AppStore.self) private var store: AppStore
    @Environment(\.openWindow) private var openWindow

    let scope: LibraryScope
    let scopeTitle: String
    let games: [GameRecord]
    @Binding var sortOrder: LibrarySortOrder
    @Binding var displayMode: LibraryDisplayMode
    var sidebarVisible: Bool = true
    var onToggleSidebar: (() -> Void)? = nil
    var onSelectGame: (String) -> Void
    var onEditGame: (String) -> Void
    var onClearScope: () -> Void

    @State private var isDropTargeted = false
    @State private var focusedGameID: String?
    @State private var gridColumns = 3

    private var sortedGames: [GameRecord] {
        switch sortOrder {
        case .defaultOrder:
            return games
        case .recentlyPlayed:
            return games.sorted { a, b in
                let da = PlayStatsStore.parseDate(store.playStats[a.id]?.lastPlayedAt)
                let db = PlayStatsStore.parseDate(store.playStats[b.id]?.lastPlayedAt)
                switch (da, db) {
                case let (lhs?, rhs?) where lhs != rhs:
                    return lhs > rhs
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                default:
                    return (Int(a.id) ?? .max) < (Int(b.id) ?? .max)
                }
            }
        case .title:
            return games.sorted {
                store.displayTitle(for: $0)
                    .localizedStandardCompare(store.displayTitle(for: $1)) == .orderedAscending
            }
        case .releaseDate:
            return games.sorted { a, b in
                let da = store.meta(for: a.id)?.work.releaseDate ?? ""
                let db = store.meta(for: b.id)?.work.releaseDate ?? ""
                if da != db { return da > db }
                return a.id < b.id
            }
        case .engine:
            return games.sorted { a, b in
                if a.gameEngine != b.gameEngine { return a.gameEngine < b.gameEngine }
                return store.displayTitle(for: a)
                    .localizedStandardCompare(store.displayTitle(for: b)) == .orderedAscending
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            contentBody
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.tsumigeyaCanvas)
        .overlay {
            if isDropTargeted {
                dropOverlay
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            handleDroppedURLs(urls)
        } isTargeted: { targeted in
            withAnimation(.easeInOut(duration: 0.15)) {
                isDropTargeted = targeted
            }
        }
    }

    // MARK: - 顶栏

    private var headerBar: some View {
        @Bindable var store = store
        let runningInScope = games.filter { store.runningGames[$0.id] != nil }.count
        return HStack(spacing: 12) {
            if !sidebarVisible, let onToggleSidebar {
                Button(action: onToggleSidebar) {
                    Image(systemName: "sidebar.leading")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help(L("切换侧边栏（⌘⌥S）"))
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(scopeTitle)
                        .font(.system(size: 18, weight: .bold))
                        .lineLimit(1)
                    Text("\(games.count)")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.14), in: Capsule())
                    if runningInScope > 0 {
                        HStack(spacing: 4) {
                            Circle().fill(Color.green).frame(width: 6, height: 6)
                            Text(String(format: L("%@ 款运行中"), "\(runningInScope)"))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.green)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.12), in: Capsule())
                    }
                }
            }

            Spacer(minLength: 8)

            SearchField(text: $store.searchText)
                .frame(minWidth: 160, maxWidth: 230)

            Menu {
                ForEach(LibrarySortOrder.allCases) { order in
                    Button {
                        sortOrder = order
                    } label: {
                        HStack {
                            Text(order.title)
                            if sortOrder == order { Image(systemName: "checkmark") }
                        }
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .help(String(format: L("排序方式：%@"), sortOrder.title))
            .accessibilityLabel(L("排序方式"))

            Picker(L("显示方式"), selection: $displayMode) {
                Image(systemName: "square.grid.2x2")
                    .tag(LibraryDisplayMode.grid)
                    .help(L("封面网格"))
                Image(systemName: "list.bullet")
                    .tag(LibraryDisplayMode.list)
                    .help(L("列表视图"))
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 68)

            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    store.toggleCoverBlur()
                }
            } label: {
                Image(systemName: store.isCoverBlurEnabled ? "eye.slash.fill" : "eye")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(store.isCoverBlurEnabled ? Color.tsumigeyaLink : .secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        store.isCoverBlurEnabled ? Color.tsumigeyaLink.opacity(0.18) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6)
                    )
            }
            .buttonStyle(.plain)
            .keyboardShortcut("h", modifiers: [.command, .shift])
            .help(store.isCoverBlurEnabled ? L("取消模糊封面（⌘⇧H）") : L("模糊封面（⌘⇧H）"))
            .accessibilityLabel(L("模糊封面"))

            Button {
                store.openAddGame()
            } label: {
                Label(L("添加游戏"), systemImage: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.tsumigeyaPrimaryLabel)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Color.tsumigeyaPrimaryFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .keyboardShortcut("o", modifiers: .command)
            .help(L("添加游戏（⌘O）"))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 11)
        .background(Color.tsumigeyaTopBar)
    }

    // MARK: - 主体

    @ViewBuilder
    private var contentBody: some View {
        if store.games.isEmpty {
            EmptyLibraryView(
                onAddGame: { store.openAddGame() },
                onBatchImport: { store.openBatchImport() }
            )
        } else if sortedGames.isEmpty {
            LibraryNoResultsView(
                hasSearch: !store.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                hasScope: scope != .all,
                onClear: {
                    store.searchText = ""
                    onClearScope()
                }
            )
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if !store.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            activeSearchBanner
                        }

                        switch displayMode {
                        case .grid:
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 204, maximum: 260), spacing: 18)],
                                spacing: 18
                            ) {
                                ForEach(sortedGames, id: \.id) { game in
                                    cardView(for: game)
                                        .id(game.id)
                                }
                            }
                        case .list:
                            LazyVStack(spacing: 6) {
                                ForEach(sortedGames, id: \.id) { game in
                                    listRowView(for: game)
                                        .id(game.id)
                                }
                            }
                        }
                    }
                    .padding(20)
                }
                .scrollIndicators(.automatic)
                .onGeometryChange(for: Int.self) { geo in
                    let usable = max(204, geo.size.width - 40)
                    return max(1, Int((usable + 18) / (204 + 18)))
                } action: { cols in
                    gridColumns = cols
                }
                .focusable()
                .focusEffectDisabled()
                .onKeyPress(.upArrow) { moveKeyboardFocus(.up, proxy: proxy) }
                .onKeyPress(.downArrow) { moveKeyboardFocus(.down, proxy: proxy) }
                .onKeyPress(.leftArrow) { moveKeyboardFocus(.left, proxy: proxy) }
                .onKeyPress(.rightArrow) { moveKeyboardFocus(.right, proxy: proxy) }
                .onKeyPress(.return) {
                    guard let focusedGameID, sortedGames.contains(where: { $0.id == focusedGameID }) else { return .ignored }
                    onSelectGame(focusedGameID)
                    return .handled
                }
                .onKeyPress(.escape) {
                    guard focusedGameID != nil else { return .ignored }
                    focusedGameID = nil
                    return .handled
                }
            }
        }
    }

    private func moveKeyboardFocus(_ direction: LibraryGalleryNavigation.Direction, proxy: ScrollViewProxy) -> KeyPress.Result {
        let items = sortedGames
        guard !items.isEmpty else { return .ignored }
        let currentIndex = focusedGameID.flatMap { id in items.firstIndex(where: { $0.id == id }) }
        let cols = displayMode == .grid ? gridColumns : 1
        guard let next = LibraryGalleryNavigation.nextIndex(
            current: currentIndex, direction: direction, count: items.count, columns: cols
        ) else { return .ignored }
        let targetID = items[next].id
        focusedGameID = targetID
        withAnimation(.easeInOut(duration: 0.14)) {
            proxy.scrollTo(targetID, anchor: .center)
        }
        return .handled
    }

    private var activeSearchBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(String(format: L("筛选「%@」· 共 %@ 项"), store.searchText, "\(sortedGames.count)"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                store.searchText = ""
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("清除搜索"))
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8))
    }

    private func cardView(for game: GameRecord) -> some View {
        LibraryGameCard.make(
            store: store,
            game: game,
            isKeyboardFocused: focusedGameID == game.id,
            onOpen: { onSelectGame(game.id) },
            onTogglePlay: { togglePlay(game) }
        )
        .equatable()
        .draggable(game.id)
        .contextMenu { gameContextMenu(for: game) }
    }

    private func listRowView(for game: GameRecord) -> some View {
        LibraryGameListRow.make(
            store: store,
            game: game,
            isKeyboardFocused: focusedGameID == game.id,
            onOpen: { onSelectGame(game.id) },
            onTogglePlay: { togglePlay(game) }
        )
        .equatable()
        .draggable(game.id)
        .contextMenu { gameContextMenu(for: game) }
    }

    @ViewBuilder
    private func gameContextMenu(for game: GameRecord) -> some View {
        let isRunning = store.runningGames[game.id] != nil
        Button(isRunning ? L("停止游戏") : L("开始游戏")) {
            togglePlay(game)
        }
        Button(L("查看详情")) {
            onSelectGame(game.id)
        }
        Divider()
        Button(L("游戏翻译…")) {
            openWindow(id: TranslationToolWindow.windowID, value: game.id)
        }
        Button(L("游戏修改器…")) {
            openWindow(id: TrainerToolWindow.windowID, value: game.id)
        }
        Menu(L("分类")) {
            if store.categories.isEmpty {
                Text(L("暂无分类"))
            } else {
                ForEach(Categories.ordered(store.categories), id: \.id) { pair in
                    let assigned = (store.assignments[game.id] ?? []).contains(pair.id)
                    Button {
                        store.setCategoryMembership(gameId: game.id, categoryId: pair.id, member: !assigned)
                    } label: {
                        HStack {
                            Text(pair.def.displayName)
                            if assigned { Image(systemName: "checkmark") }
                        }
                    }
                }
            }
            Divider()
            Button(L("新建分类…")) { store.beginCreateCategory() }
        }
        Divider()
        Button(L("查找并关联作品…")) { store.beginManualRJ(gameId: game.id) }
        Button(L("编辑游戏…")) { onEditGame(game.id) }
        Button(L("在访达中显示")) { store.revealInFinder(game: game) }
        Divider()
        Button(L("从游戏库移除…"), role: .destructive) { store.confirmDelete(game: game) }
    }

    private func togglePlay(_ game: GameRecord) {
        if store.runningGames[game.id] != nil {
            store.stop(game: game)
        } else {
            store.launch(game: game)
        }
    }

    private var dropOverlay: some View {
        ZStack {
            Color.tsumigeyaAccent.opacity(0.10)
            VStack(spacing: 10) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(Color.tsumigeyaAccent)
                Text(L("松开以添加游戏"))
                    .font(.headline)
                Text(L("单个游戏目录直接识别，合集目录自动进入批量入库"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(28)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.tsumigeyaAccent, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
            )
        }
        .allowsHitTesting(false)
    }

    private func handleDroppedURLs(_ urls: [URL]) -> Bool {
        let local = urls.filter(\.isFileURL)
        guard let first = local.first else { return false }
        if local.count == 1 {
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: first.path, isDirectory: &isDir)
            guard exists else { return false }
            if isDir.boolValue {
                // 能直接识别出引擎的文件夹走单游戏添加，否则视为合集目录进入批量扫描。
                if (try? store.inspectGameFolder(first.path)) != nil {
                    store.openAddGame(initialPath: first.path)
                } else {
                    store.openBatchImport(folder: first.path)
                }
            } else {
                store.openAddGame(initialPath: first.path)
            }
            return true
        }
        let parent = first.deletingLastPathComponent().path
        store.openBatchImport(folder: parent)
        return true
    }
}

// MARK: - 4:3 封面卡片

struct LibraryGameCard: View, Equatable {
    let artwork: ArtworkSource
    let title: String
    let subtitle: String
    let engineLabel: String
    let rjCode: String?
    let isRunning: Bool
    let isRuntimeMissing: Bool
    let isBlurred: Bool
    var isKeyboardFocused: Bool = false
    let helpText: String
    let onOpen: () -> Void
    let onTogglePlay: () -> Void

    @State private var isHovered = false

    nonisolated static func == (lhs: LibraryGameCard, rhs: LibraryGameCard) -> Bool {
        lhs.artwork == rhs.artwork
            && lhs.title == rhs.title
            && lhs.subtitle == rhs.subtitle
            && lhs.engineLabel == rhs.engineLabel
            && lhs.rjCode == rhs.rjCode
            && lhs.isRunning == rhs.isRunning
            && lhs.isRuntimeMissing == rhs.isRuntimeMissing
            && lhs.isBlurred == rhs.isBlurred
            && lhs.isKeyboardFocused == rhs.isKeyboardFocused
            && lhs.helpText == rhs.helpText
    }

    @MainActor
    static func make(
        store: AppStore,
        game: GameRecord,
        isKeyboardFocused: Bool = false,
        onOpen: @escaping () -> Void,
        onTogglePlay: @escaping () -> Void
    ) -> LibraryGameCard {
        let title = store.displayTitle(for: game)
        let work = store.meta(for: game.id)?.work
        let engineDef = EngineRegistry.find(folder: game.gameEngine)
        let engineName = engineDef?.name ?? game.gameEngine
        let runtimeMissing = (engineDef?.launchable == true) && !store.isEngineInstalled(game.gameEngine)
        let rj = (work?.isExternal == false && !(work?.rj.isEmpty ?? true)) ? work?.rj : nil
        return LibraryGameCard(
            artwork: ArtworkSource(
                url: store.artworkURL(for: game, preferPreview: false),
                external: work?.isExternal == true,
                title: title
            ),
            title: title,
            subtitle: work?.circle ?? engineName,
            engineLabel: engineName,
            rjCode: rj,
            isRunning: store.runningGames[game.id] != nil,
            isRuntimeMissing: runtimeMissing,
            isBlurred: store.isCoverBlurEnabled,
            isKeyboardFocused: isKeyboardFocused,
            helpText: game.gamePath,
            onOpen: onOpen,
            onTogglePlay: onTogglePlay
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                GameArtwork(source: artwork, contentMode: .fill, isBlurred: isBlurred, showBlurBadge: true)
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .clipped()

                // 左上角仅在运行中展示轻质胶囊；未安装引擎移至底部克制提示，保持封面画面干净。
                if isRunning {
                    HStack(spacing: 5) {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                        Text(L("正在游玩"))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.62), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
                    .padding(9)
                }

                // 悬停快捷启动浮层
                if isHovered {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Button(action: onTogglePlay) {
                                Label(
                                    isRunning ? L("停止") : L("开始游戏"),
                                    systemImage: isRunning ? "stop.fill" : "play.fill"
                                )
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(isRunning ? Color.white : Color.tsumigeyaPrimaryLabel)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    isRunning ? Color.red : Color.tsumigeyaPrimaryFill,
                                    in: Capsule()
                                )
                                .shadow(color: .black.opacity(0.32), radius: 8, y: 3)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(10)
                    }
                    .background(
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.50)],
                            startPoint: .center,
                            endPoint: .bottom
                        )
                    )
                    .transition(.opacity)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: 34, alignment: .topLeading)

                HStack(spacing: 6) {
                    if isRuntimeMissing {
                        Circle()
                            .fill(Color.tsumigeyaCaution)
                            .frame(width: 5.5, height: 5.5)
                            .help(L("需安装引擎"))
                    }
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let trailing = rjCode ?? (subtitle != engineLabel ? engineLabel : nil) {
                        Text(trailing)
                            .font(.system(size: 10, design: rjCode != nil ? .monospaced : .default))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    (isHovered || isKeyboardFocused)
                        ? AnyShapeStyle(Color.tsumigeyaLink.opacity(isKeyboardFocused ? 0.72 : 0.55))
                        : AnyShapeStyle(Color.tsumigeyaCardStroke),
                    lineWidth: isKeyboardFocused ? 1.5 : (isHovered ? 1.2 : 1)
                )
        )
        .shadow(
            color: .black.opacity(isHovered ? 0.28 : 0.14),
            radius: isHovered ? 14 : 6,
            y: isHovered ? 6 : 3
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture(perform: onOpen)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .help(helpText)
    }
}

// MARK: - 列表模式行

struct LibraryGameListRow: View, Equatable {
    let artwork: ArtworkSource
    let title: String
    let circle: String?
    let engineLabel: String
    let rjCode: String?
    let isRunning: Bool
    let isRuntimeMissing: Bool
    let isBlurred: Bool
    var isKeyboardFocused: Bool = false
    let helpText: String
    let onOpen: () -> Void
    let onTogglePlay: () -> Void

    @State private var isHovered = false

    nonisolated static func == (lhs: LibraryGameListRow, rhs: LibraryGameListRow) -> Bool {
        lhs.artwork == rhs.artwork
            && lhs.title == rhs.title
            && lhs.circle == rhs.circle
            && lhs.engineLabel == rhs.engineLabel
            && lhs.rjCode == rhs.rjCode
            && lhs.isRunning == rhs.isRunning
            && lhs.isRuntimeMissing == rhs.isRuntimeMissing
            && lhs.isBlurred == rhs.isBlurred
            && lhs.isKeyboardFocused == rhs.isKeyboardFocused
            && lhs.helpText == rhs.helpText
    }

    @MainActor
    static func make(
        store: AppStore,
        game: GameRecord,
        isKeyboardFocused: Bool = false,
        onOpen: @escaping () -> Void,
        onTogglePlay: @escaping () -> Void
    ) -> LibraryGameListRow {
        let title = store.displayTitle(for: game)
        let work = store.meta(for: game.id)?.work
        let engineDef = EngineRegistry.find(folder: game.gameEngine)
        let engineName = engineDef?.name ?? game.gameEngine
        let runtimeMissing = (engineDef?.launchable == true) && !store.isEngineInstalled(game.gameEngine)
        let rj = (work?.isExternal == false && !(work?.rj.isEmpty ?? true)) ? work?.rj : nil
        return LibraryGameListRow(
            artwork: ArtworkSource(
                url: store.artworkURL(for: game, preferPreview: false),
                external: work?.isExternal == true,
                title: title
            ),
            title: title,
            circle: work?.circle,
            engineLabel: engineName,
            rjCode: rj,
            isRunning: store.runningGames[game.id] != nil,
            isRuntimeMissing: runtimeMissing,
            isBlurred: store.isCoverBlurEnabled,
            isKeyboardFocused: isKeyboardFocused,
            helpText: game.gamePath,
            onOpen: onOpen,
            onTogglePlay: onTogglePlay
        )
    }

    var body: some View {
        HStack(spacing: 12) {
            GameArtwork(source: artwork, contentMode: .fill, isBlurred: isBlurred)
                .frame(width: 64, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    if isRunning {
                        HStack(spacing: 4) {
                            Circle().fill(Color.green).frame(width: 6, height: 6)
                            Text(L("正在游玩")).font(.caption2).foregroundStyle(.green)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.green.opacity(0.12), in: Capsule())
                    } else if isRuntimeMissing {
                        Text(L("需安装引擎"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
                    }
                }

                HStack(spacing: 8) {
                    if let circle, !circle.isEmpty {
                        Text(circle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Text(engineLabel).font(.caption).foregroundStyle(.tertiary)
                    if let rjCode {
                        Text(rjCode).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                    }
                }
            }

            Spacer(minLength: 8)

            Button(action: onTogglePlay) {
                Label(
                    isRunning ? L("停止") : L("开始游戏"),
                    systemImage: isRunning ? "stop.fill" : "play.fill"
                )
                .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .opacity(isHovered || isRunning ? 1 : 0.72)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            (isHovered || isKeyboardFocused) ? Color.tsumigeyaAccent.opacity(0.08) : Color.tsumigeyaSurface,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    (isHovered || isKeyboardFocused)
                        ? Color.tsumigeyaAccent.opacity(isKeyboardFocused ? 0.65 : 0.35)
                        : Color.tsumigeyaBorder,
                    lineWidth: isKeyboardFocused ? 1.3 : 1
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture(perform: onOpen)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

// MARK: - 空库引导页

struct EmptyLibraryView: View {
    let onAddGame: () -> Void
    let onBatchImport: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.tsumigeyaAccent.opacity(0.24), Color.tsumigeyaAccentSoft.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 72, height: 72)
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(Color.tsumigeyaAccent)
            }

            VStack(spacing: 6) {
                Text(L("欢迎来到 Tsumigeya"))
                    .font(.system(size: 22, weight: .bold))
                Text(L("把已解压好的游戏文件夹拖进来，或从下方添加第一款作品。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 12) {
                Button(action: onAddGame) {
                    Label(L("添加第一个游戏"), systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button(action: onBatchImport) {
                    Label(L("批量扫描目录…"), systemImage: "folder.badge.plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }

            Text(L("请保留完整游戏目录，不要单独抽出 .exe 文件。"))
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(36)
        .frame(maxWidth: 480)
        .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.tsumigeyaBorder, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
