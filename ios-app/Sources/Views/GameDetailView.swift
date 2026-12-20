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
                VStack(alignment: .leading, spacing: 16) {
                    heroCover(game: game, meta: meta)
                    actionSection(game: game, mode: mode)
                    infoSection(game: game, meta: meta, mode: mode, stats: stats)
                    categorySection(game: game)
                    if let samples = meta?.sampleImageURLs, !samples.isEmpty {
                        sampleGallerySection(urls: samples)
                    }
                    if let desc = meta?.description, !desc.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L("作品简介"))
                                .font(.headline)
                            Text(desc)
                                .font(.subheadline)
                                .foregroundStyle(.primary.opacity(0.85))
                                .lineSpacing(4)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(IOSTheme.cardBackground, in: RoundedRectangle(cornerRadius: IOSTheme.cardCornerRadius))
                        .overlay(
                            RoundedRectangle(cornerRadius: IOSTheme.cardCornerRadius)
                                .strokeBorder(IOSTheme.borderColor, lineWidth: 0.75)
                        )
                    }

                    IOSGameUserNoteCard(store: store, gameID: game.id)
                }
                .padding()
            }
            .background(IOSTheme.pageBackground)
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
                .fixedSize(horizontal: false, vertical: true)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(IOSTheme.borderColor, lineWidth: 0.75)
                )

            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                Label(L("更换封面"), systemImage: "photo")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.68), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 0.8))
                    .padding(10)
            }
        }
    }

    private func actionSection(game: GameRecord, mode: IOSPlayMode) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                Task { await store.launchGame(game) }
            } label: {
                Label(L("启动游戏"), systemImage: "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!mode.isLaunchable)

            HStack(spacing: 10) {
                Button {
                    showSavesSheet = true
                } label: {
                    Label(L("存档"), systemImage: "externaldrive")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.bordered)

                Button {
                    showAssistanceSheet = true
                } label: {
                    Label(L("辅助"), systemImage: "wand.and.stars")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.bordered)
            }

            if case .unavailable(let reason) = mode {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.orange)
                        .font(.subheadline)
                    Text(reason)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(IOSTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(IOSTheme.borderColor, lineWidth: 0.75)
                )
            }
        }
    }

    private func infoSection(game: GameRecord, meta: DlsiteWork?, mode: IOSPlayMode, stats: PlayStatsRecord?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text(meta?.circle ?? L("未知社团"))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let rj = meta?.rj, !rj.isEmpty {
                    Text(rj)
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(IOSTheme.subtleFill, in: Capsule())
                }
            }

            IOSFlowLayout(spacing: 10, lineSpacing: 6) {
                Label(mode.badgeText, systemImage: "cpu")
                if let stats, stats.totalSeconds > 0 {
                    Label(PlayStatsStore.formatDuration(seconds: stats.totalSeconds), systemImage: "clock")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if let tags = meta?.tags, !tags.isEmpty {
                Divider()
                IOSFlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(tags, id: \.self) { tag in
                        Text(tag)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(IOSTheme.subtleFill, in: Capsule())
                    }
                }
            }
        }
        .padding(14)
        .background(IOSTheme.cardBackground, in: RoundedRectangle(cornerRadius: IOSTheme.cardCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: IOSTheme.cardCornerRadius)
                .strokeBorder(IOSTheme.borderColor, lineWidth: 0.75)
        )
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

private struct IOSGameUserNoteCard: View {
    @Bindable var store: IOSAppStore
    let gameID: String

    @State private var status: GamePlayStatus = .untracked
    @State private var noteDraft = ""
    @State private var savedHint = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("游玩状态与笔记"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if savedHint {
                    Text(L("已保存"))
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }

            Picker(L("游玩状态"), selection: $status) {
                ForEach(GamePlayStatus.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: status) { _, newValue in
                persist(status: newValue, note: noteDraft)
            }

            TextField(L("记录通关进度、卡关提示或个人感想…"), text: $noteDraft, axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)
                .font(.footnote)

            HStack {
                Spacer()
                Button(L("保存笔记")) {
                    persist(status: status, note: noteDraft)
                    savedHint = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(IOSTheme.cardBackground, in: RoundedRectangle(cornerRadius: IOSTheme.cardCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: IOSTheme.cardCornerRadius)
                .strokeBorder(IOSTheme.borderColor, lineWidth: 0.75)
        )
        .task(id: gameID) {
            let existing = store.userNotes[gameID] ?? GameUserNote()
            status = existing.status
            noteDraft = existing.note
            savedHint = false
        }
    }

    private func persist(status: GamePlayStatus, note: String) {
        var entry = store.userNotes[gameID] ?? GameUserNote()
        entry.status = status
        entry.note = note
        entry.updatedAt = ISO8601DateFormatter().string(from: Date())
        store.saveUserNote(entry, for: gameID)
    }
}
