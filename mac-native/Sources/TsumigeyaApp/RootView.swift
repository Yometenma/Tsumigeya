// 游戏库采用 macOS 原生侧边栏：分类在左侧，详情在右侧，空选择时只展示欢迎页。
import SwiftUI
import AppKit
import TsumigeyaCore

struct RootView: View {
    @Environment(AppStore.self) private var store: AppStore
    @State private var selection: String?
    @State private var editingGameID: String?
    @State private var page: AppPage = .library
    @State private var sidebarVisible = true
    @State private var collapsedGroups: Set<String> = []
    private let loadsOnAppear: Bool

    init(selection: String? = nil, loadsOnAppear: Bool = true, initialPage: AppPage = .library) {
        _page = State(initialValue: initialPage)
        _selection = State(initialValue: selection)
        self.loadsOnAppear = loadsOnAppear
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
        VStack(spacing: 0) {
            topBar
            Divider()
            dataDirectoryNotice
            HStack(spacing: 0) {
                // 保持侧边栏视图挂载，只收缩宽度；如果直接用 if 移除整个子树，
                // macOS 窗口在切换详情／欢迎页时偶尔会吞掉下一次“显示侧边栏”点击。
                // 侧边栏始终保留在层级中，但由外层容器真正收缩到 0；
                // 这样收起后不会留下窄条，也不会让内部固定宽度挤占内容区。
                ZStack(alignment: .leading) {
                    librarySidebar
                        .frame(width: 248)
                        .frame(maxHeight: .infinity)
                }
                .frame(width: sidebarVisible ? 248 : 0)
                .frame(maxHeight: .infinity)
                .clipped()
                .opacity(sidebarVisible ? 1 : 0)
                .allowsHitTesting(sidebarVisible)

                Divider()
                    .frame(width: sidebarVisible ? 1 : 0)
                    .opacity(sidebarVisible ? 1 : 0)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 1100, maxWidth: .infinity, minHeight: 700, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(Color.tsumigeyaAccent)
        .task {
            guard loadsOnAppear else { return }
            await store.load()
            store.refreshInstalledEngines()
            store.refreshEngineEntries()
            if !store.runningGames.isEmpty { store.startRunningPoll() }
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
        .onChange(of: store.filteredGameIDs) { _, ids in
            if let selection, !ids.contains(selection) { self.selection = nil }
        }
    }

    @ViewBuilder
    private var dataDirectoryNotice: some View {
        if let warning = store.dataDirWarning {
            Label(String(format: L("原数据目录不可用，当前使用：%@"), "\(warning.switchedTo)"), systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.orange)
                .textSelection(.enabled)
                .padding(10)
        }
    }

    private var topBar: some View {
        @Bindable var store = store
        return HStack(spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    sidebarVisible.toggle()
                }
            } label: {
                Image(systemName: sidebarVisible ? "sidebar.leading" : "sidebar.trailing")
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("s", modifiers: [.command, .option])
            .accessibilityLabel(sidebarVisible ? L("收起侧边栏") : L("显示侧边栏"))
            .help(sidebarVisible ? L("收起侧边栏（⌘⌥S）") : L("显示侧边栏（⌘⌥S）"))

            Label("Tsumigeya", systemImage: "gamecontroller.fill")
                .font(.system(size: 15, weight: .bold))

            Spacer(minLength: 12)

            if page == .library {
                SearchField(text: $store.searchText)
                    .frame(width: 240)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if page == .library {
                Button { store.openAddGame() } label: {
                    Label(L("添加游戏"), systemImage: "plus")
                }
                .keyboardShortcut("o", modifiers: .command)
                .help(L("添加游戏（⌘O）"))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var librarySidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(L("游戏库"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                libraryMenu
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(store.groups) { group in
                        DisclosureGroup(isExpanded: groupExpansion(for: group.id)) {
                            // ⚠️ 内层也必须是 `LazyVStack`：一个大分类展开时，
                            //    `VStack` 会一次性实例化整组 `SidebarGameRow`（连同封面视图），
                            //    外层 `LazyVStack` 只懒到「分组」这一层，管不到组内。
                            LazyVStack(spacing: 2) {
                                ForEach(group.games, id: \.id) { game in
                                    sidebarRow(for: game)
                                        // 行内容只在下面这几项变化时重绘；
                                        // `store` 的任何其它变化（后台抓取、下载进度…）都不再穿透进来。
                                        .equatable()
                                }
                            }
                            .padding(.top, 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } label: {
                            HStack(spacing: 6) {
                                Text(group.title)
                                Spacer(minLength: 4)
                                Text("\(group.games.count)")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                    }

                    if store.groups.isEmpty && !store.games.isEmpty {
                        Text(L("没有匹配的作品"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(12)
                    }
                }
                .padding(.vertical, 10)
            }

            Spacer(minLength: 8)
            Divider()
            VStack(spacing: 2) {
                sidebarNavigationButton(.engines, systemImage: "gearshape", title: L("引擎管理"))
                sidebarNavigationButton(.settings, systemImage: "slider.horizontal.3", title: L("设置"))
            }
            .padding(8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var libraryMenu: some View {
        Menu {
            Button(L("全部作品")) { store.activeCategory = nil }
            if !store.categories.isEmpty {
                Divider()
                ForEach(Categories.ordered(store.categories), id: \.id) { pair in
                    Button {
                        store.activeCategory = store.activeCategory == pair.id ? nil : pair.id
                    } label: {
                        HStack {
                            Text(pair.def.name)
                            if store.activeCategory == pair.id { Image(systemName: "checkmark") }
                        }
                    }
                }
            }
            Divider()
            Button(L("收起所有分类")) { collapsedGroups = Set(store.groups.map(\.id)) }
            Button(L("展开所有分类")) { collapsedGroups.removeAll() }
            Button(L("新建分类…")) { store.beginCreateCategory() }
            Divider()
            Button(L("批量补全作品信息")) { store.isBatchMetaPresented = true }
                .disabled(store.games.isEmpty)
            Button(L("批量入库")) { store.isBatchAdding = true }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 24, height: 24)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .accessibilityLabel(L("游戏库菜单"))
        .help(L("游戏库菜单"))
    }

    private func groupExpansion(for id: String) -> Binding<Bool> {
        Binding(
            get: { !collapsedGroups.contains(id) },
            set: { expanded in
                if expanded { collapsedGroups.remove(id) }
                else { collapsedGroups.insert(id) }
            }
        )
    }

    /// 把一条游戏记录压成侧边栏一行（派生字段在 `SidebarGameRow.make` 里算一次）。
    private func sidebarRow(for game: GameRecord) -> SidebarGameRow {
        SidebarGameRow.make(store: store, game: game, isSelected: selection == game.id) {
            page = .library
            selection = game.id
        }
    }

    private func sidebarNavigationButton(_ target: AppPage, systemImage: String, title: String) -> some View {
        Button {
            page = target
        } label: {
            Label(title, systemImage: systemImage)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(page == target ? Color.secondary.opacity(0.12) : .clear,
                            in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .foregroundStyle(page == target ? .primary : .secondary)
    }

    @ViewBuilder
    private var content: some View {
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
            } else if store.games.isEmpty {
                WelcomeView()
            } else if store.filteredGames.isEmpty {
                LibraryNoResultsView()
            } else if let id = selection, let game = store.game(id: id) {
                GameDetailView(game: game, onEdit: { editingGameID = game.id }, onManageEngines: { page = .engines })
                    .id(game.id)
            } else {
                WelcomeView()
            }
        case .engines:
            EnginesPage()
        case .settings:
            SettingsPage()
        }
    }
}

struct SidebarGameRow: View, Equatable {
    /// 行里只放**渲染所需的最小不可变字段**：不订阅 `AppStore`。
    ///
    /// ⚠️ 之前这里持有 `@EnvironmentObject store` 并直接读 `game`：
    ///    任何一次 store 变更（后台抓取进度、封面缓存、运行状态…）都会把
    ///    整个侧边栏每一行都标脏 —— 懒加载省下的实例化又被重绘吃掉。
    ///    现在等值判据就是这几个字段，别的变化穿透不进来。
    let artwork: ArtworkSource
    let title: String
    let engineLabel: String
    let isSelected: Bool
    let isRunning: Bool
    let helpText: String
    let action: () -> Void

    /// 闭包不参与比较：`action` 每次重绘都是新值，比较它等于永不命中缓存。
    ///
    /// ⚠️ 必须写 `nonisolated`：`Equatable` 的 `==` 是非隔离要求，
    ///    而 `View` 里的闭包让这个类型默认落到了 main actor 上（Swift 6 会报错）。
    nonisolated static func == (lhs: SidebarGameRow, rhs: SidebarGameRow) -> Bool {
        lhs.artwork == rhs.artwork && lhs.title == rhs.title
            && lhs.engineLabel == rhs.engineLabel && lhs.isSelected == rhs.isSelected
            && lhs.isRunning == rhs.isRunning && lhs.helpText == rhs.helpText
    }

    /// 把一条游戏记录压成行所需的**最小不可变字段**（唯一一处派生点）。
    ///
    /// ⚠️ 派生字段（封面地址、作品名、引擎名）在这里算一次并作为值传下去，
    ///    行本身不订阅 `AppStore`；配合 `Equatable`，无关状态变化不触发重绘。
    @MainActor
    static func make(store: AppStore, game: GameRecord, isSelected: Bool, action: @escaping () -> Void) -> SidebarGameRow {
        let title = store.displayTitle(for: game)
        return SidebarGameRow(
            artwork: ArtworkSource(
                url: store.artworkURL(for: game, preferPreview: false),
                external: store.meta(for: game.id)?.work.isExternal == true,
                title: title),
            title: title,
            engineLabel: EngineRegistry.find(folder: game.gameEngine)?.name ?? game.gameEngine,
            isSelected: isSelected,
            isRunning: store.runningGames[game.id] != nil,
            helpText: game.gamePath,
            action: action)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                GameArtwork(source: artwork)
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        Circle()
                            .fill(isRunning ? Color.green : Color.secondary.opacity(0.35))
                            .frame(width: 5, height: 5)
                        Text(isRunning ? L("正在游玩") : engineLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(isSelected ? Color.secondary.opacity(0.16) : .clear,
                        in: RoundedRectangle(cornerRadius: 9))
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .buttonStyle(.plain)
        .help(helpText)
    }
}
// MARK: - 搜索框

/// 自绘搜索框。
///
/// ⚠️ 不用 `.searchable(placement:)`：那是**给工具栏/侧边栏**挂搜索的标准 API，
///    在自定义顶栏里用会因为「没有原生容器」而位置错乱（实测过）。
///    自绘一个小的更好控制，而且样式与 mac 一致（圆角 + 放大镜 + 清除按钮）。
struct SearchField: View {
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 5) {
            Button { isFocused = true } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("f", modifiers: .command)
            .accessibilityLabel(L("搜索游戏"))
            .help(L("搜索游戏（⌘F）"))
            TextField(L("搜索名称、社团、标签或路径"), text: $text)
            .focused($isFocused)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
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
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
    }
}

// MARK: - 无匹配结果

struct LibraryNoResultsView: View {
    @Environment(AppStore.self) private var store: AppStore

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text(L("没有匹配的游戏")).font(.title2)
            Text(L("试试其他关键词，或清除筛选。"))
                .foregroundStyle(.secondary)
            Button(L("清除筛选")) {
                store.searchText = ""
                store.activeCategory = nil
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 空选择时的欢迎页

struct WelcomeView: View {
    var body: some View {
        Text("Tsumigeya")
            .font(.system(size: 34, weight: .semibold, design: .rounded))
            .tracking(1.2)
            .foregroundStyle(Color(nsColor: .labelColor))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(22)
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
        // 编辑目标独立于列表筛选；保存标题后即使不再匹配搜索，也不能关闭尚未保存完的表单。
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
            AddGameWizard()
                .environment(store)
        }
        .sheet(isPresented: $store.isBatchAdding) {
            BatchImportView().environment(store)
        }
        .sheet(isPresented: Binding(
            get: { store.isBatchMetaPresented },
            set: { if !$0 { store.closeBatchMeta() } }
        )) {
            BatchMetadataView().environment(store)
        }
        // 新建分类（输入名字的小弹窗）
        .sheet(isPresented: $store.isCreatingCategory) {
            CreateCategorySheet()
                .environment(store)
        }
        // 查找弹窗独立于当前筛选；关闭时取消任务，防止晚到结果被误确认。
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
        // 删除游戏确认
        .alert(L("从游戏库移除？"), isPresented: Binding(
            get: { store.pendingDelete != nil },
            set: { if !$0 { store.cancelPendingDelete() } }
        ), presenting: store.pendingDelete) { game in
            // ⚠️ **必须说清「不会删游戏文件」** ——
            //    用户最怕的是「点一下把游戏删没了」。
            //    实际只删库里的记录，游戏目录原样不动。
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
        // 删除分类确认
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
