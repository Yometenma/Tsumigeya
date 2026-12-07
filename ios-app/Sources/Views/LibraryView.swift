import SwiftUI
import TsumigeyaCore
import UniformTypeIdentifiers

struct LibraryView: View {
    @Bindable var store: IOSAppStore

    @State private var showFileImporter = false
    @State private var showNewCategoryAlert = false
    @State private var newCategoryName = ""

    private let gridColumns = [
        GridItem(.adaptive(minimum: 156, maximum: 220), spacing: 14)
    ]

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
                    Button {
                        store.useGridLayout.toggle()
                        store.saveSettings()
                    } label: {
                        Image(systemName: store.useGridLayout ? "list.bullet" : "square.grid.2x2")
                    }
                    .accessibilityLabel(L("切换视图"))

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
                allowedContentTypes: [.folder, .zip],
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
            VStack(alignment: .leading, spacing: 14) {
                categoryBar
                if store.isBatchRunning {
                    HStack(spacing: 10) {
                        ProgressView(value: Double(store.batchCompleted), total: Double(max(1, store.batchTotal)))
                        Text("\(store.batchCompleted)/\(store.batchTotal) \(store.batchProgressText)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal)
                }

                if store.filteredGames.isEmpty {
                    ContentUnavailableView.search(text: store.searchText)
                        .padding(.top, 40)
                } else if store.useGridLayout {
                    LazyVGrid(columns: gridColumns, spacing: 14) {
                        ForEach(store.filteredGames, id: \.id) { game in
                            NavigationLink {
                                GameDetailView(store: store, gameID: game.id)
                            } label: {
                                GameGridCard(store: store, game: game)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(store.filteredGames, id: \.id) { game in
                            NavigationLink {
                                GameDetailView(store: store, gameID: game.id)
                            } label: {
                                GameListRow(store: store, game: game)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
            }
            .padding(.vertical, 10)
        }
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(id: nil, title: L("全部 (%lld)", store.games.count))
                ForEach(Categories.ordered(store.categories), id: \.id) { item in
                    categoryChip(id: item.id, title: item.def.name)
                        .contextMenu {
                            Button(role: .destructive) {
                                Task { await store.deleteCategory(id: item.id) }
                            } label: {
                                Label(L("删除分类"), systemImage: "trash")
                            }
                        }
                }
            }
            .padding(.horizontal)
        }
    }

    private func categoryChip(id: String?, title: String) -> some View {
        let selected = store.activeCategory == id
        return Button {
            store.activeCategory = id
        } label: {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    selected ? AnyShapeStyle(IOSTheme.accent) : AnyShapeStyle(Color(.secondarySystemFill)),
                    in: Capsule())
                .foregroundStyle(selected ? .white : .primary)
        }
    }
}

struct CoverArtworkView: View {
    let coverURL: String?
    let dataDir: String
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Rectangle().fill(Color(.secondarySystemBackground))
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

private struct GameGridCard: View {
    let store: IOSAppStore
    let game: GameRecord

    var body: some View {
        let meta = store.metadata(for: game.id)?.work
        let mode = store.playMode(for: game)

        VStack(alignment: .leading, spacing: 6) {
            CoverArtworkView(coverURL: meta?.coverUrl, dataDir: store.dataDir)
                .aspectRatio(IOSTheme.coverAspectRatio, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: IOSTheme.cardCornerRadius))
                .overlay(alignment: .topTrailing) {
                    Text(mode.badgeText)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(6)
                }

            Text(meta?.title ?? game.gameTitle)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)

            if let circle = meta?.circle, !circle.isEmpty {
                Text(circle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

private struct GameListRow: View {
    let store: IOSAppStore
    let game: GameRecord

    var body: some View {
        let meta = store.metadata(for: game.id)?.work
        let mode = store.playMode(for: game)

        HStack(spacing: 12) {
            CoverArtworkView(coverURL: meta?.coverUrl, dataDir: store.dataDir)
                .frame(width: 88, height: 66)
                .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 4) {
                Text(meta?.title ?? game.gameTitle)
                    .font(.headline)
                    .lineLimit(1)
                if let circle = meta?.circle, !circle.isEmpty {
                    Text(circle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text(mode.badgeText)
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(mode.isLaunchable ? IOSTheme.accent.opacity(0.16) : Color.secondary.opacity(0.16), in: Capsule())
                    if let rj = meta?.rj, !rj.isEmpty {
                        Text(rj).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}
