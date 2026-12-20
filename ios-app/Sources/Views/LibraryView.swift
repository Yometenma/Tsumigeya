import SwiftUI
import TsumigeyaCore
import UniformTypeIdentifiers

struct LibraryView: View {
    @Bindable var store: IOSAppStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var showFileImporter = false
    @State private var showNewCategoryAlert = false
    @State private var newCategoryName = ""

    private let gridColumns = [
        GridItem(.adaptive(minimum: 158, maximum: 220), spacing: 14)
    ]

    private var shouldShowRecentStrip: Bool {
        store.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && store.activeCategory == nil
            && !store.recentPlayableGames.isEmpty
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.isLoading && store.games.isEmpty {
                    ProgressView(L("正在加载游戏库…"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let loadError = store.loadError {
                    ContentUnavailableView(
                        L("无法读取游戏库"),
                        systemImage: "exclamationmark.triangle",
                        description: Text(loadError))
                } else if store.games.isEmpty {
                    emptyLibraryView
                } else {
                    contentView
                }
            }
            .navigationTitle(L("游戏库"))
            .searchable(text: $store.searchText, prompt: L("搜索作品名、社团、RJ 号或标签"))
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if store.isImporting || store.isBatchRunning {
                        ProgressView()
                    }

                    Menu {
                        Section(L("排序方式")) {
                            ForEach(IOSAppStore.LibrarySortMode.allCases) { mode in
                                Button {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        store.sortMode = mode
                                    }
                                } label: {
                                    if store.sortMode == mode {
                                        Label(mode.title, systemImage: "checkmark")
                                    } else {
                                        Text(mode.title)
                                    }
                                }
                            }
                        }
                        Divider()
                        Toggle(L("仅看可运行"), isOn: $store.onlyShowLaunchable)
                        Divider()
                        Button {
                            store.useGridLayout.toggle()
                            store.saveSettings()
                        } label: {
                            Label(
                                store.useGridLayout ? L("切换为列表视图") : L("切换为画廊视图"),
                                systemImage: store.useGridLayout ? "list.bullet" : "square.grid.2x2"
                            )
                        }
                    } label: {
                        Image(systemName: store.onlyShowLaunchable || store.sortMode != .defaultOrder
                            ? "line.3.horizontal.decrease.circle.fill"
                            : "line.3.horizontal.decrease.circle")
                    }
                    .accessibilityLabel(L("排序与筛选"))

                    Menu {
                        Button {
                            showFileImporter = true
                        } label: {
                            Label(L("导入文件夹或 ZIP"), systemImage: "folder.badge.plus")
                        }
                        Button {
                            Task { await store.scanSandboxGamesFolder() }
                        } label: {
                            Label(L("扫描「文件」Games 目录"), systemImage: "arrow.clockwise.circle")
                        }
                        Divider()
                        Button {
                            showNewCategoryAlert = true
                        } label: {
                            Label(L("新建分类"), systemImage: "tag.fill")
                        }
                        Button {
                            Task { await store.runBatchDirectMetadataFetch() }
                        } label: {
                            Label(L("批量补全含编号作品"), systemImage: "sparkles")
                        }
                        .disabled(store.isBatchRunning)
                    } label: {
                        Image(systemName: "plus.circle.fill")
                    }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.folder, .zip] + (UTType(filenameExtension: "7z").map { [$0] } ?? []),
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let first = urls.first {
                    Task { await store.importGame(from: first) }
                }
            }
            .alert(L("新建分类"), isPresented: $showNewCategoryAlert) {
                TextField(L("分类名称"), text: $newCategoryName)
                Button(L("创建")) {
                    let name = newCategoryName
                    newCategoryName = ""
                    Task { await store.createCategory(name: name) }
                }
                Button(L("取消"), role: .cancel) { newCategoryName = "" }
            }
            .refreshable {
                await store.reloadLibrary()
            }
        }
    }

    private var emptyLibraryView: some View {
        ContentUnavailableView {
            Label(L("游戏库还是空的"), systemImage: "books.vertical")
        } description: {
            Text(L("可导入游戏文件夹或 ZIP 压缩包，也可通过系统「文件」App 将游戏目录放入「我的 iPhone/iPad → Tsumigeya → Games」后点击扫描。"))
        } actions: {
            Button(L("导入文件夹或 ZIP")) {
                showFileImporter = true
            }
            .buttonStyle(.borderedProminent)

            Button(L("扫描 Games 目录")) {
                Task { await store.scanSandboxGamesFolder() }
            }
            .buttonStyle(.bordered)
        }
    }

    private var contentView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if shouldShowRecentStrip {
                    continuePlayingSection
                }

                VStack(alignment: .leading, spacing: 10) {
                    categoryBar
                    summaryStrip
                }

                if store.isBatchRunning {
                    HStack(spacing: 10) {
                        ProgressView(value: Double(store.batchCompleted), total: Double(max(1, store.batchTotal)))
                            .tint(IOSTheme.accent)
                        Text("\(store.batchCompleted)/\(store.batchTotal) \(store.batchProgressText)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(12)
                    .background(IOSTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 16)
                }

                if store.filteredGames.isEmpty {
                    if store.searchText.isEmpty {
                        ContentUnavailableView(
                            L("暂无符合筛选条件的作品"),
                            systemImage: "line.3.horizontal.decrease.circle",
                            description: Text(L("可尝试切换分类或关闭「仅看可运行」筛选。"))
                        )
                        .padding(.top, 36)
                    } else {
                        ContentUnavailableView.search(text: store.searchText)
                            .padding(.top, 36)
                    }
                } else if store.useGridLayout {
                    LazyVGrid(columns: gridColumns, spacing: 14) {
                        ForEach(store.filteredGames, id: \.id) { game in
                            NavigationLink {
                                GameDetailView(store: store, gameID: game.id)
                            } label: {
                                GameGridCard(store: store, game: game, isDark: colorScheme == .dark)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(store.filteredGames, id: \.id) { game in
                            NavigationLink {
                                GameDetailView(store: store, gameID: game.id)
                            } label: {
                                GameListRow(store: store, game: game, isDark: colorScheme == .dark)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(IOSTheme.pageBackground)
    }

    private var continuePlayingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("继续游玩"))
                .font(.headline)
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(store.recentPlayableGames, id: \.id) { game in
                        ContinuePlayingCard(store: store, game: game)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var summaryStrip: some View {
        HStack(spacing: 8) {
            Text(L("共 %lld 款 · %lld 款可运行", Int64(store.filteredGames.count), Int64(store.filteredGames.filter { store.playMode(for: $0).isLaunchable }.count)))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer()
            if store.onlyShowLaunchable {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        store.onlyShowLaunchable = false
                    }
                } label: {
                    Label(L("仅看可运行"), systemImage: "xmark.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(IOSTheme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(IOSTheme.accent.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(id: nil, title: L("全部"), count: store.games.count)
                ForEach(Categories.ordered(store.categories), id: \.id) { item in
                    categoryChip(id: item.id, title: item.def.name, count: store.gameCount(inCategory: item.id))
                        .contextMenu {
                            Button(role: .destructive) {
                                Task { await store.deleteCategory(id: item.id) }
                            } label: {
                                Label(L("删除分类"), systemImage: "trash")
                            }
                        }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func categoryChip(id: String?, title: String, count: Int) -> some View {
        let selected = store.activeCategory == id
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                store.activeCategory = id
            }
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.subheadline.weight(selected ? .semibold : .medium))
                Text("\(count)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .background(
                        selected ? Color.white.opacity(0.2) : IOSTheme.subtleFill,
                        in: Capsule()
                    )
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(
                selected ? AnyShapeStyle(IOSTheme.accent) : AnyShapeStyle(IOSTheme.cardBackground),
                in: Capsule()
            )
            .foregroundStyle(selected ? .white : .primary)
            .overlay(
                Capsule()
                    .strokeBorder(selected ? Color.clear : IOSTheme.borderColor, lineWidth: 0.75)
            )
            .shadow(color: selected ? IOSTheme.accent.opacity(0.24) : .clear, radius: 5, y: 2)
        }
        .buttonStyle(.plain)
    }
}

struct CoverArtworkView: View {
    let coverURL: String?
    let dataDir: String
    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(Color(.secondarySystemBackground))
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "gamecontroller")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                }
            }
            .clipped()
            .task(id: coverURL) {
                image = await ArtworkCache.shared.image(for: coverURL, dataDir: dataDir)
            }
    }
}

private struct ContinuePlayingCard: View {
    let store: IOSAppStore
    let game: GameRecord

    var body: some View {
        let meta = store.metadata(for: game.id)?.work
        let stats = store.playStats[game.id]

        ZStack(alignment: .bottomLeading) {
            NavigationLink {
                GameDetailView(store: store, gameID: game.id)
            } label: {
                ZStack(alignment: .bottomLeading) {
                    CoverArtworkView(coverURL: meta?.coverUrl, dataDir: store.dataDir)
                        .frame(width: 268, height: 146)

                    LinearGradient(
                        colors: [.clear, .black.opacity(0.35), .black.opacity(0.86)],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    HStack(alignment: .bottom, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(store.displayTitle(for: game))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if let stats, stats.totalSeconds > 0 {
                                Label(PlayStatsStore.formatDuration(seconds: stats.totalSeconds), systemImage: "clock.fill")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.82))
                            }
                        }
                        Spacer(minLength: 42)
                    }
                    .padding(12)
                }
            }
            .buttonStyle(.plain)

            HStack {
                Spacer()
                Button {
                    Task { await store.launchGame(game) }
                } label: {
                    Image(systemName: "play.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(IOSTheme.accent, in: Circle())
                        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                }
                .buttonStyle(.plain)
                .padding(12)
            }
        }
        .frame(width: 268, height: 146)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(.white.opacity(0.16), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.14), radius: 8, y: 4)
    }
}

private struct GameGridCard: View {
    let store: IOSAppStore
    let game: GameRecord
    let isDark: Bool

    var body: some View {
        let meta = store.metadata(for: game.id)?.work
        let mode = store.playMode(for: game)
        let stats = store.playStats[game.id]

        VStack(alignment: .leading, spacing: 0) {
            CoverArtworkView(coverURL: meta?.coverUrl, dataDir: store.dataDir)
                .aspectRatio(IOSTheme.coverAspectRatio, contentMode: .fit)
                .fixedSize(horizontal: false, vertical: true)

            Divider()
                .opacity(0.35)

            VStack(alignment: .leading, spacing: 4) {
                Text(store.displayTitle(for: game))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if let circle = meta?.circle, !circle.isEmpty {
                    Text(circle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                HStack(spacing: 5) {
                    if mode.isLaunchable {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                    }
                    Text(mode.shortBadgeText)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(mode.isLaunchable ? Color.primary.opacity(0.78) : Color.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if let stats, stats.totalSeconds > 0 {
                        Text(PlayStatsStore.formatDuration(seconds: stats.totalSeconds))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if let rj = meta?.rj, !rj.isEmpty {
                        Text(rj)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(IOSTheme.cardBackground, in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(IOSTheme.borderColor, lineWidth: isDark ? 0.9 : 0.6)
        )
        .shadow(
            color: isDark ? .black.opacity(0.28) : .black.opacity(0.07),
            radius: isDark ? 6 : 8,
            y: isDark ? 2 : 3
        )
    }
}

private struct GameListRow: View {
    let store: IOSAppStore
    let game: GameRecord
    let isDark: Bool

    var body: some View {
        let meta = store.metadata(for: game.id)?.work
        let mode = store.playMode(for: game)
        let stats = store.playStats[game.id]

        HStack(spacing: 12) {
            CoverArtworkView(coverURL: meta?.coverUrl, dataDir: store.dataDir)
                .frame(width: 96, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 11))
                .overlay(
                    RoundedRectangle(cornerRadius: 11)
                        .strokeBorder(IOSTheme.borderColor, lineWidth: 0.5)
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(store.displayTitle(for: game))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let circle = meta?.circle, !circle.isEmpty {
                    Text(circle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        if mode.isLaunchable {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 6, height: 6)
                        }
                        Text(mode.shortBadgeText)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(mode.isLaunchable ? .primary : .secondary)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(IOSTheme.subtleFill, in: Capsule())

                    if let rj = meta?.rj, !rj.isEmpty {
                        Text(rj)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    if let stats, stats.totalSeconds > 0 {
                        Text("· \(PlayStatsStore.formatDuration(seconds: stats.totalSeconds))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(10)
        .background(IOSTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(IOSTheme.borderColor, lineWidth: isDark ? 0.9 : 0.6)
        )
        .shadow(
            color: isDark ? .black.opacity(0.22) : .black.opacity(0.05),
            radius: 6,
            y: 2
        )
    }
}
