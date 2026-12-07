import PhotosUI
import SwiftUI
import TsumigeyaCore

struct GameDetailView: View {
    @Bindable var store: IOSAppStore
    let gameID: String
    @Environment(\.dismiss) private var dismiss

    @State private var showEditSheet = false
    @State private var showMetadataSheet = false
    @State private var showSavesSheet = false
    @State private var showAssistanceSheet = false
    @State private var showDeleteConfirm = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var lightboxSelection: Int?

    var body: some View {
        if let game = store.game(id: gameID) {
            let meta = store.metadata(for: game.id)?.work
            let mode = store.playMode(for: game)
            let stats = store.playStats[game.id]

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    heroCover(game: game, meta: meta)
                    actionSection(game: game, mode: mode)
                    infoSection(game: game, meta: meta, stats: stats)
                    categorySection(game: game)
                    if let samples = meta?.sampleImageURLs, !samples.isEmpty {
                        sampleGallerySection(urls: samples)
                    }
                    if let desc = meta?.description, !desc.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("作品简介"))
                                .font(.headline)
                            Text(desc)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle(meta?.title ?? game.gameTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button(L("编辑")) { showEditSheet = true }
                    Menu {
                        Button { showMetadataSheet = true } label: {
                            Label(L("刮削 / 关联元数据"), systemImage: "magnifyingglass")
                        }
                        Button { showSavesSheet = true } label: {
                            Label(L("存档备份与导入"), systemImage: "externaldrive")
                        }
                        Button { showAssistanceSheet = true } label: {
                            Label(L("翻译与修改器"), systemImage: "wand.and.stars")
                        }
                        Divider()
                        Button(role: .destructive) { showDeleteConfirm = true } label: {
                            Label(L("从游戏库移除"), systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showEditSheet) {
                GameEditSheet(store: store, game: game)
            }
            .sheet(isPresented: $showMetadataSheet) {
                MetadataLookupSheet(store: store, game: game)
            }
            .sheet(isPresented: $showSavesSheet) {
                SaveManagementSheet(store: store, game: game)
            }
            .sheet(isPresented: $showAssistanceSheet) {
                AssistanceSheet(store: store, game: game)
            }
            .fullScreenCover(isPresented: Binding(
                get: { lightboxSelection != nil },
                set: { if !$0 { lightboxSelection = nil } }
            )) {
                if let samples = meta?.sampleImageURLs, !samples.isEmpty {
                    SampleImageLightboxView(
                        urls: samples,
                        dataDir: store.dataDir,
                        initialIndex: lightboxSelection ?? 0
                    ) {
                        lightboxSelection = nil
                    }
                }
            }
            .confirmationDialog(L("移除作品"), isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button(L("仅移出游戏库（保留沙盒文件）"), role: .destructive) {
                    Task {
                        await store.deleteGame(game, deleteSandboxFiles: false)
                        dismiss()
                    }
                }
                Button(L("移出游戏库并删除沙盒内游戏文件"), role: .destructive) {
                    Task {
                        await store.deleteGame(game, deleteSandboxFiles: true)
                        dismiss()
                    }
                }
                Button(L("取消"), role: .cancel) {}
            }
            .onChange(of: selectedPhotoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        await store.saveCustomCover(data: data, for: game)
                    }
                    selectedPhotoItem = nil
                }
            }
        } else {
            ContentUnavailableView(L("作品已不存在"), systemImage: "questionmark.folder")
        }
    }

    private func heroCover(game: GameRecord, meta: DlsiteWork?) -> some View {
        ZStack(alignment: .bottomTrailing) {
            CoverArtworkView(coverURL: meta?.coverUrl, dataDir: store.dataDir)
                .aspectRatio(IOSTheme.coverAspectRatio, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16))

            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                Label(L("更换封面"), systemImage: "photo")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(10)
            }
        }
    }

    private func actionSection(game: GameRecord, mode: IOSPlayMode) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button {
                    Task { await store.launchGame(game) }
                } label: {
                    Label(L("启动游戏"), systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!mode.isLaunchable)

                Button {
                    showSavesSheet = true
                } label: {
                    Label(L("存档"), systemImage: "externaldrive")
                }
                .buttonStyle(.bordered)

                Button {
                    showAssistanceSheet = true
                } label: {
                    Label(L("辅助"), systemImage: "wand.and.stars")
                }
                .buttonStyle(.bordered)
            }

            if case .unavailable(let reason) = mode {
                Label(reason, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func infoSection(game: GameRecord, meta: DlsiteWork?, stats: PlayStatsRecord?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(meta?.circle ?? L("未知社团"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                if let rj = meta?.rj, !rj.isEmpty {
                    Text(rj)
                        .font(.caption.monospaced())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }
            }

            HStack(spacing: 16) {
                Label(EngineRegistry.find(folder: game.gameEngine)?.name ?? game.gameEngine, systemImage: "cpu")
                if let stats, stats.totalSeconds > 0 {
                    Label(PlayStatsStore.formatDuration(seconds: stats.totalSeconds), systemImage: "clock")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if let tags = meta?.tags, !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(tags, id: \.self) { tag in
                            Text(tag)
                                .font(.caption2)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color(.secondarySystemFill), in: Capsule())
                        }
                    }
                }
            }
        }
    }

    private func sampleGallerySection(urls: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("作品预览图（%lld）", urls.count))
                .font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                        Button {
                            lightboxSelection = index
                        } label: {
                            CoverArtworkView(coverURL: url, dataDir: store.dataDir)
                                .frame(width: 176, height: 112)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func categorySection(game: GameRecord) -> some View {
        let ordered = Categories.ordered(store.categories)
        let assigned = Set(store.assignments[game.id] ?? [])
        return Group {
            if !ordered.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("分类"))
                        .font(.headline)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(ordered, id: \.id) { item in
                                let isMember = assigned.contains(item.id)
                                Button {
                                    Task {
                                        await store.setCategoryMembership(
                                            gameID: game.id,
                                            categoryID: item.id,
                                            member: !isMember)
                                    }
                                } label: {
                                    Label(item.def.name, systemImage: isMember ? "checkmark.circle.fill" : "circle")
                                        .font(.caption)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            isMember ? IOSTheme.accent.opacity(0.18) : Color(.secondarySystemFill),
                                            in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct SampleImageLightboxView: View {
    let urls: [String]
    let dataDir: String
    let initialIndex: Int
    let onClose: () -> Void

    @State private var currentIndex: Int

    init(urls: [String], dataDir: String, initialIndex: Int, onClose: @escaping () -> Void) {
        self.urls = urls
        self.dataDir = dataDir
        self.initialIndex = initialIndex
        self.onClose = onClose
        _currentIndex = State(initialValue: initialIndex)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            TabView(selection: $currentIndex) {
                ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                    ZoomableArtworkImage(coverURL: url, dataDir: dataDir)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .automatic))

            HStack {
                Text("\(currentIndex + 1) / \(urls.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.white)
                }
            }
            .padding()
        }
    }
}

private struct ZoomableArtworkImage: View {
    let coverURL: String
    let dataDir: String
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        .task(id: coverURL) {
            image = await ArtworkCache.shared.image(for: coverURL, dataDir: dataDir)
        }
    }
}
