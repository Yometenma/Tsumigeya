// 主界面基于 macOS 原生 NavigationSplitView：左侧为收藏维度与工具导航栏，右侧为 4:3 封面书架与沉浸式详情页。
import SwiftUI
import AppKit
import TsumigeyaCore

struct RootView: View {
    @Environment(AppStore.self) private var store: AppStore
    @Environment(\.openSettings) private var openSettings

    @State private var selection: String?
    @State private var editingGameID: String?
    @State private var page: AppPage = .library
    @State private var scope: LibraryScope = .all
    @State private var sortOrder: LibrarySortOrder = .defaultOrder
    @State private var displayMode: LibraryDisplayMode = .grid
    @State private var sidebarVisible = true
    @State private var dropTargetCategoryID: String?
    private let loadsOnAppear: Bool

    private static let lastSelectionDefaultsKey = "Tsumigeya.lastSelectedGameID"
    private static let sortOrderDefaultsKey = "Tsumigeya.librarySortOrder"
    private static let displayModeDefaultsKey = "Tsumigeya.libraryDisplayMode"

    init(selection: String? = nil, loadsOnAppear: Bool = true, initialPage: AppPage = .library) {
        _page = State(initialValue: initialPage)
        _selection = State(initialValue: selection)
        self.loadsOnAppear = loadsOnAppear
        if loadsOnAppear {
            if let rawSort = UserDefaults.standard.string(forKey: Self.sortOrderDefaultsKey),
               let savedSort = LibrarySortOrder(rawValue: rawSort) {
                _sortOrder = State(initialValue: savedSort)
            }
            if let rawMode = UserDefaults.standard.string(forKey: Self.displayModeDefaultsKey),
               let savedMode = LibraryDisplayMode(rawValue: rawMode) {
                _displayMode = State(initialValue: savedMode)
            }
        }
    }

    enum AppPage: String, CaseIterable, Identifiable {
        case library, engines, settings

        var id: String { rawValue }
        var title: String {
            switch self {
            case .library: return L("游戏库")
            case .engines: return L("引擎管理")
            case .settings: return L("设置")
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if sidebarVisible {
                navigationSidebar
                    .frame(width: 232)
                    .frame(maxHeight: .infinity)

                Divider()
            }

            VStack(spacing: 0) {
                dataDirectoryNotice
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.tsumigeyaCanvas)
        }
        .frame(minWidth: 880, maxWidth: .infinity, minHeight: 620, maxHeight: .infinity)
        .background(Color.tsumigeyaCanvas)
        .overlay(alignment: .bottom) {
            if let toast = store.toast {
                HStack(spacing: 8) {
                    Image(systemName: toast.systemImage)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(toast.text)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.tsumigeyaCard, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
                .padding(.bottom, 22)
                .allowsHitTesting(false)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.18), value: store.toast)
        .tint(Color.tsumigeyaControlTint)
        .task {
            guard loadsOnAppear else { return }
            await store.load()
            if selection == nil,
               let savedID = UserDefaults.standard.string(forKey: Self.lastSelectionDefaultsKey),
               store.game(id: savedID) != nil {
                selection = savedID
            }
            store.refreshInstalledEngines()
            store.refreshEngineEntries()
            if !store.runningGames.isEmpty { store.startRunningPoll() }
        }
        .onChange(of: selection) { _, newValue in
            guard loadsOnAppear else { return }
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: Self.lastSelectionDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.lastSelectionDefaultsKey)
            }
        }
        .onChange(of: sortOrder) { _, newValue in
            guard loadsOnAppear else { return }
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.sortOrderDefaultsKey)
        }
        .onChange(of: displayMode) { _, newValue in
            guard loadsOnAppear else { return }
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.displayModeDefaultsKey)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.refreshRunningFromAppActivation()
        }
        .modifier(AppPresentations(editingGameID: $editingGameID))
        .onChange(of: store.editRequest, initial: true) { _, id in
            guard let id else { return }
            editingGameID = id
            _ = store.consumeEditRequest()
        }
        .onChange(of: store.lastAddedGameID) { _, id in
            guard let id = store.consumeLastAddedGameID() else { return }
            page = .library
            scope = .all
            store.activeCategory = nil
            selection = id
        }
        .onChange(of: store.filteredGameIDs) { _, ids in
            if let selection, !ids.contains(selection) { self.selection = nil }
        }
        .onChange(of: store.categories) { _, categories in
            if case .category(let id) = scope, categories[id] == nil {
                scope = .all
                store.activeCategory = nil
            }
        }
    }

    // MARK: - 侧边导航栏

    private var navigationSidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.tsumigeyaLink)
                Text("Tsumigeya")
                    .font(.system(size: 15, weight: .bold))
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        sidebarVisible.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.leading")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("s", modifiers: [.command, .option])
                .help(L("切换侧边栏（⌘⌥S）"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    sidebarSection(L("游戏库")) {
                        sidebarScopeRow(
                            .all,
                            title: L("全部作品"),
                            icon: "square.grid.2x2",
                            count: store.games.count
                        )
                        if !store.runningGames.isEmpty || scope == .running {
                            sidebarScopeRow(
                                .running,
                                title: L("正在运行"),
                                icon: "play.circle.fill",
                                iconTint: .green,
                                count: store.runningGames.count
                            )
                        }
                        sidebarScopeRow(
                            .unlinked,
                            title: L("待补全资料"),
                            icon: "sparkles",
                            count: unlinkedCount
                        )
                    }

                    sidebarCategorySection

                    sidebarSection(L("工具")) {
                        sidebarPageRow(
                            .engines,
                            title: L("引擎管理"),
                            icon: "cpu",
                            badgeCount: store.missingRuntimeGameCount,
                            badgeTint: .secondary
                        )
                        sidebarActionRow(
                            title: L("批量入库…"),
                            icon: "folder.badge.plus"
                        ) {
                            store.openBatchImport()
                        }
                        Button {
                            store.isBatchMetaPresented = true
                        } label: {
                            HStack(spacing: 8) {
                                if store.batchMetaRunning {
                                    ProgressView()
                                        .controlSize(.mini)
                                        .frame(width: 16)
                                } else {
                                    Image(systemName: "wand.and.stars")
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 16)
                                }
                                Text(store.batchMetaRunning ? L("正在批量补全…") : L("批量补全作品信息…"))
                                    .font(.system(size: 12.5, weight: store.batchMetaRunning ? .semibold : .medium))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if store.batchMetaRunning {
                                    Text("\(store.batchMetaProcessedCount)/\(store.batchMetaItems.count)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(store.games.isEmpty)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.automatic)

            Divider()

            HStack(spacing: 4) {
                Button {
                    openSettings()
                } label: {
                    Label(L("设置…"), systemImage: "gearshape")
                        .font(.system(size: 12.5, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(L("打开设置窗口（⌘,）"))
            }
            .padding(8)
        }
        .background(Color.tsumigeyaSidebar)
    }

    private var sidebarCategorySection: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(L("分类"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    store.beginCreateCategory()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(L("新建分类…"))
                .accessibilityLabel(L("新建分类…"))
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 2)

            let ordered = Categories.ordered(store.categories)
            if ordered.isEmpty {
                Text(L("关联作品信息后将自动归类"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
            } else {
                ForEach(ordered, id: \.id) { pair in
                    let isDropTargeted = dropTargetCategoryID == pair.id
                    sidebarScopeRow(
                        .category(pair.id),
                        title: pair.def.displayName,
                        icon: categoryIcon(for: pair.def),
                        count: countForCategory(pair.id),
                        highlightedDrop: isDropTargeted
                    )
                    .contextMenu {
                        Button(L("重命名分类…")) {
                            store.beginRenameCategory(id: pair.id, name: pair.def.name)
                        }
                        Button(L("删除分类…"), role: .destructive) {
                            store.confirmDeleteCategory(id: pair.id, name: pair.def.displayName)
                        }
                    }
                    .dropDestination(for: String.self) { gameIDs, _ in
                        var handled = false
                        for gameID in gameIDs where store.game(id: gameID) != nil {
                            store.setCategoryMembership(gameId: gameID, categoryId: pair.id, member: true)
                            handled = true
                        }
                        return handled
                    } isTargeted: { targeted in
                        dropTargetCategoryID = targeted ? pair.id : (dropTargetCategoryID == pair.id ? nil : dropTargetCategoryID)
                    }
                }
            }

            let unassigned = unassignedCount
            if unassigned > 0 || scope == .unassigned {
                sidebarScopeRow(
                    .unassigned,
                    title: L("未分类"),
                    icon: "tray",
                    count: unassigned
                )
            }
        }
    }

    private func sidebarSection<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.bottom, 2)
            content()
        }
    }

    private func sidebarScopeRow(
        _ target: LibraryScope,
        title: String,
        icon: String,
        iconTint: Color? = nil,
        count: Int,
        highlightedDrop: Bool = false
    ) -> some View {
        let active = page == .library && scope == target
        return Button {
            selectScope(target)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(iconTint ?? (active ? Color.tsumigeyaLink : .secondary))
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? .primary : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(active ? .primary : .tertiary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                highlightedDrop
                    ? Color.primary.opacity(0.14)
                    : (active ? Color.primary.opacity(0.09) : Color.clear),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(highlightedDrop ? Color.tsumigeyaLink : Color.clear, lineWidth: 1.2)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sidebarPageRow(
        _ target: AppPage,
        title: String,
        icon: String,
        badgeCount: Int = 0,
        badgeTint: Color = .secondary
    ) -> some View {
        let active = page == target
        return Button {
            page = target
            selection = nil
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(active ? Color.tsumigeyaLink : .secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? .primary : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(badgeTint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(badgeTint.opacity(0.14), in: Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                active ? Color.primary.opacity(0.09) : Color.clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sidebarActionRow(
        title: String,
        icon: String,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
    }

    // MARK: - 主内容区

    @ViewBuilder
    private var detailContent: some View {
        switch page {
        case .library:
            if store.isLoading {
                ProgressView(L("正在加载游戏库…"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = store.loadError {
                ContentUnavailableView {
                    Label(L("游戏库读取失败"), systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error).textSelection(.enabled)
                } actions: {
                    Button(L("重新加载")) { Task { await store.load() } }
                    Button(L("打开数据目录")) {
                        NSWorkspace.shared.open(URL(fileURLWithPath: store.dataDir))
                    }
                }
            } else if let id = selection, let game = store.game(id: id) {
                GameDetailView(
                    game: game,
                    backTitle: scopeTitle,
                    sidebarVisible: sidebarVisible,
                    onToggleSidebar: {
                        withAnimation(.easeInOut(duration: 0.18)) { sidebarVisible.toggle() }
                    },
                    onBack: { selection = nil },
                    onEdit: { editingGameID = game.id },
                    onManageEngines: {
                        selection = nil
                        page = .engines
                    },
                    onFilterByKeyword: { keyword in
                        selection = nil
                        page = .library
                        scope = .all
                        store.activeCategory = nil
                        store.searchText = keyword
                    }
                )
                .id(game.id)
            } else {
                LibraryGalleryView(
                    scope: scope,
                    scopeTitle: scopeTitle,
                    games: scopedGames,
                    sortOrder: $sortOrder,
                    displayMode: $displayMode,
                    sidebarVisible: sidebarVisible,
                    onToggleSidebar: {
                        withAnimation(.easeInOut(duration: 0.18)) { sidebarVisible.toggle() }
                    },
                    onSelectGame: { id in selection = id },
                    onEditGame: { id in editingGameID = id },
                    onClearScope: { selectScope(.all) }
                )
            }
        case .engines:
            EnginesPage(
                sidebarVisible: sidebarVisible,
                onToggleSidebar: {
                    withAnimation(.easeInOut(duration: 0.18)) { sidebarVisible.toggle() }
                }
            )
        case .settings:
            SettingsPage(
                sidebarVisible: sidebarVisible,
                onToggleSidebar: {
                    withAnimation(.easeInOut(duration: 0.18)) { sidebarVisible.toggle() }
                }
            )
        }
    }

    @ViewBuilder
    private var dataDirectoryNotice: some View {
        if let warning = store.dataDirWarning {
            HStack(spacing: 8) {
                Label(
                    String(format: L("原数据目录不可用，当前使用：%@"), "\(warning.switchedTo)"),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.callout)
                .foregroundStyle(.orange)
                .textSelection(.enabled)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.08))
            Divider()
        }
    }

    // MARK: - 范围与统计派生

    private func selectScope(_ target: LibraryScope) {
        page = .library
        scope = target
        selection = nil
        if case .category(let id) = target {
            store.activeCategory = id
        } else {
            store.activeCategory = nil
        }
    }

    private var scopeTitle: String {
        switch scope {
        case .all: return L("全部作品")
        case .running: return L("正在运行")
        case .unlinked: return L("待补全资料")
        case .unassigned: return L("未分类")
        case .category(let id): return store.categories[id]?.displayName ?? L("分类")
        }
    }

    private var scopedGames: [GameRecord] {
        let base = store.filteredGames
        switch scope {
        case .all, .category:
            return base
        case .running:
            return base.filter { store.runningGames[$0.id] != nil }
        case .unlinked:
            return base.filter { store.meta(for: $0.id) == nil }
        case .unassigned:
            return base.filter { game in
                let ids = store.assignments[game.id] ?? []
                return ids.isEmpty || ids.allSatisfy { store.categories[$0] == nil }
            }
        }
    }

    private var unlinkedCount: Int {
        store.games.filter { store.meta(for: $0.id) == nil }.count
    }

    private var unassignedCount: Int {
        store.games.filter { game in
            let ids = store.assignments[game.id] ?? []
            return ids.isEmpty || ids.allSatisfy { store.categories[$0] == nil }
        }.count
    }

    private func countForCategory(_ id: String) -> Int {
        store.games.filter { (store.assignments[$0.id] ?? []).contains(id) }.count
    }

    private func categoryIcon(for def: CategoryDef) -> String {
        switch def.sourceWorkType {
        case "RPG": return "shield.lefthalf.filled"
        case "ADV": return "book.closed"
        case "SLG": return "map"
        case "ACT": return "bolt"
        case "PZL": return "puzzlepiece.extension"
        default: return "folder"
        }
    }
}

// MARK: - 搜索框

struct SearchField: View {
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Button { isFocused = true } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("f", modifiers: .command)
            .accessibilityLabel(L("搜索游戏"))
            .help(L("搜索游戏（⌘F）"))

            TextField(L("搜索名称、社团、标签或路径"), text: $text)
                .focused($isFocused)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .onExitCommand {
                    if !text.isEmpty { text = "" }
                    isFocused = false
                }
                .onKeyPress(.escape) {
                    if !text.isEmpty { text = "" }
                    isFocused = false
                    return .handled
                }

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("清除搜索"))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isFocused ? Color.tsumigeyaAccent.opacity(0.6) : Color.tsumigeyaBorder)
        )
    }
}

// MARK: - 无匹配结果

struct LibraryNoResultsView: View {
    var hasSearch = true
    var hasScope = false
    var onClear: () -> Void = {}

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
            Text(L("没有匹配的游戏"))
                .font(.title3.weight(.semibold))
            Text(hasSearch ? L("试试其他关键词，或清除筛选。") : L("当前分组下还没有作品。"))
                .font(.callout)
                .foregroundStyle(.secondary)
            if hasSearch || hasScope {
                Button(L("清除筛选"), action: onClear)
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 游戏 id 是字符串，而模态表单需要稳定的 Identifiable 目标。
struct GameSheetTarget: Identifiable {
    let id: String
}

/// 弹窗与导航拆开，避免根视图的泛型链过长、拖慢 Swift 的类型检查。
private struct AppPresentations: ViewModifier {
    @Environment(AppStore.self) private var store: AppStore
    @Binding var editingGameID: String?

    func body(content: Content) -> some View {
        @Bindable var store = store
        content
        .sheet(item: Binding(
            get: { editingGameID.map(GameSheetTarget.init(id:)) },
            set: { if $0 == nil { editingGameID = nil } }
        )) { target in
            if let game = store.game(id: target.id) {
                GameEditView(game: game, onDone: { editingGameID = nil })
                    .environment(store)
                    .frame(minWidth: 720, idealWidth: 800, minHeight: 600, idealHeight: 720)
            }
        }
        .sheet(isPresented: $store.isAddingGame) {
            AddGameWizard(initialPath: store.pendingDropPath)
                .environment(store)
        }
        .sheet(isPresented: $store.isBatchAdding) {
            BatchImportView(initialRootFolder: store.pendingBatchScanFolder)
                .environment(store)
        }
        .sheet(isPresented: Binding(
            get: { store.isBatchMetaPresented },
            set: { if !$0 { store.hideBatchMetaSheet() } }
        )) {
            BatchMetadataView().environment(store)
        }
        .sheet(isPresented: $store.isCreatingCategory) {
            CreateCategorySheet()
                .environment(store)
        }
        .sheet(item: Binding(
            get: { store.pendingRenameCategory.map { GameSheetTarget(id: $0.id) } },
            set: { if $0 == nil { store.closeRenameCategory() } }
        )) { _ in
            if let pair = store.pendingRenameCategory {
                RenameCategorySheet(categoryID: pair.id, currentName: pair.name)
                    .environment(store)
            }
        }
        .sheet(item: Binding(
            get: { store.isBatchMetaPresented ? nil : store.manualRJFor.map(GameSheetTarget.init(id:)) },
            set: { if $0 == nil { store.closeManualRJ() } }
        )) { target in
            ManualRJSheet(gameId: target.id)
                .environment(store)
        }
        .alert(L("操作未完成"), isPresented: Binding(
            get: { store.operationError != nil },
            set: { if !$0 { store.operationError = nil } }
        )) {
            Button(L("好"), role: .cancel) { store.operationError = nil }
        } message: {
            Text(store.operationError ?? "")
        }
        .alert(L("从游戏库移除？"), isPresented: Binding(
            get: { store.pendingDelete != nil },
            set: { if !$0 { store.cancelPendingDelete() } }
        ), presenting: store.pendingDelete) { game in
            Button(L("移除"), role: .destructive) {
                store.confirmPendingDelete()
            }
            Button(L("取消"), role: .cancel) {
                store.cancelPendingDelete()
            }
        } message: { game in
            Text(String(format: L("「%@」会从游戏库移除。\n\n"), "\(store.displayTitle(for: game))")
                 + L("**游戏文件不会被删除**，只是不再显示在列表里。")
                 + L("游玩记录和分类归属也会一起清掉。"))
        }
        .alert(L("删除分类？"), isPresented: Binding(
            get: { store.pendingDeleteCategory != nil },
            set: { if !$0 { store.cancelDeleteCategory() } }
        ), presenting: store.pendingDeleteCategory) { pair in
            Button(L("删除"), role: .destructive) {
                store.confirmPendingDeleteCategory()
            }
            Button(L("取消"), role: .cancel) {
                store.cancelDeleteCategory()
            }
        } message: { pair in
            Text(String(format: L("分类「%@」会被删除。\n\n"), "\(pair.name)")
                 + L("**游戏不会被删除**，只是它们不再属于这个分类。作品类型分类删除后不会在刷新资料时自动重建；新建同名类型分类可重新启用。"))
        }
    }
}
