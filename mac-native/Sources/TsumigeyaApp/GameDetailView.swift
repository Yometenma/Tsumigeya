// 沉浸式作品详情页：4:3 封面 + 柔和模糊背景 Hero，缺运行时就地一键安装，启动配置支持行内编辑，
// 翻译与实时辅助可从独立工具窗打开以便停靠在游戏窗口旁。
import SwiftUI
import AppKit
import TsumigeyaCore

struct GameDetailView: View {
    let game: GameRecord
    var backTitle: String? = nil
    var sidebarVisible: Bool = true
    var onToggleSidebar: (() -> Void)? = nil
    var onBack: (() -> Void)? = nil
    var onEdit: (() -> Void)? = nil
    var onManageEngines: (() -> Void)? = nil
    var onFilterByKeyword: ((String) -> Void)? = nil

    @Environment(AppStore.self) private var store: AppStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme

    enum DetailTab: String, CaseIterable, Identifiable {
        case overview, saves, runtime

        var id: String { rawValue }
        var title: String {
            switch self {
            case .overview: return L("作品概览")
            case .saves: return L("存档")
            case .runtime: return L("启动配置")
            }
        }
    }

    @State private var showsRelocation = false
    @State private var showsDiagnostics = false
    @State private var tab: DetailTab
    @State private var lookup = GameDetailLookup()
    @State private var folderFacts: GameFolderFacts?
    @State private var inlineArgs: [String: JSONValue] = [:]
    @State private var inlineArgsLoadedFor: String?
    @State private var inlineArgsError: String?
    @State private var inlineArgsSaved = false
    @State private var inlineSavedTask: Task<Void, Never>?

    private var folderFactsKey: String {
        [game.id, game.gamePath,
         store.settingString(.preferredLanguage),
         store.settingString(.fallbackLanguage)]
            .joined(separator: "\u{1F}")
    }

    init(
        game: GameRecord,
        backTitle: String? = nil,
        sidebarVisible: Bool = true,
        onToggleSidebar: (() -> Void)? = nil,
        onBack: (() -> Void)? = nil,
        onEdit: (() -> Void)? = nil,
        onManageEngines: (() -> Void)? = nil,
        onFilterByKeyword: ((String) -> Void)? = nil,
        initialTab: DetailTab = .overview
    ) {
        self.game = game
        self.backTitle = backTitle
        self.sidebarVisible = sidebarVisible
        self.onToggleSidebar = onToggleSidebar
        self.onBack = onBack
        self.onEdit = onEdit
        self.onManageEngines = onManageEngines
        self.onFilterByKeyword = onFilterByKeyword
        _tab = State(initialValue: initialTab)
        _inlineArgs = State(initialValue: game.gameArgs ?? [:])
        _inlineArgsLoadedFor = State(initialValue: game.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            stickyTopBar
            if tab != .overview {
                Divider()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if tab == .overview {
                        heroBanner
                    }

                    banners
                        .padding(.horizontal, 24)
                        .padding(.top, tab == .overview ? 14 : 18)

                    bodyContent(for: tab)
                        .frame(maxWidth: 920, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 20)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
        }
        .background(Color.tsumigeyaCanvas)
        .task(id: game) {
            syncInlineArgsIfNeeded(force: false)
            guard store.meta(for: game.id) == nil else { return }
            await lookup.load(game: game)
        }
        .task(id: folderFactsKey) {
            let path = game.gamePath
            let preferred = store.settingString(.preferredLanguage)
            let fallback = store.settingString(.fallbackLanguage)
            let facts = await Task.detached(priority: .utility) {
                GameFolderProbe.facts(gamePath: path, preferred: preferred, fallback: fallback)
            }.value
            guard !Task.isCancelled else { return }
            folderFacts = facts
        }
        .onChange(of: game.gameArgs) { _, _ in
            syncInlineArgsIfNeeded(force: true)
        }
        .onDisappear {
            inlineSavedTask?.cancel()
            inlineSavedTask = nil
        }
        .sheet(isPresented: $showsDiagnostics) {
            LaunchDiagnosticsView(game: game, onManageEngines: onManageEngines)
                .environment(store)
        }
        .sheet(isPresented: $showsRelocation) {
            RelocateGameView(game: game).environment(store)
        }
    }

    // MARK: - 吸顶导航与操作条

    private var stickyTopBar: some View {
        HStack(spacing: 12) {
            if !sidebarVisible, let onToggleSidebar {
                Button(action: onToggleSidebar) {
                    Image(systemName: "sidebar.leading")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help(L("展开侧边栏（⌘⌥S）"))
                .accessibilityLabel(L("展开侧边栏"))
            }

            if let onBack {
                Button(action: onBack) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(backTitle ?? L("游戏库"))
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
                }
                .buttonStyle(.plain)
                .keyboardShortcut("[", modifiers: .command)
                .help(L("返回游戏库（⌘[）"))
            }

            if tab != .overview {
                Text(store.displayTitle(for: game))
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            HStack(spacing: 2) {
                ForEach(DetailTab.allCases) { item in
                    let selected = tab == item
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            tab = item
                        }
                    } label: {
                        Text(item.title)
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? .primary : .secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(colorScheme == .dark ? Color(white: 0.20) : Color.white)
                                        .shadow(
                                            color: .black.opacity(colorScheme == .dark ? 0.25 : 0.08),
                                            radius: colorScheme == .dark ? 2 : 3,
                                            y: 1
                                        )
                                }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(
                colorScheme == .dark ? Color(white: 0.12) : Color.black.opacity(0.055),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.tsumigeyaBorder, lineWidth: 0.75)
            )

            Spacer(minLength: 8)

            if tab != .overview {
                compactPrimaryButton
            }

            Button {
                openWindow(id: TranslationToolWindow.windowID, value: game.id)
            } label: {
                Label(L("翻译"), systemImage: "character.bubble")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(L("打开独立「游戏翻译」窗口"))

            Button {
                openWindow(id: TrainerToolWindow.windowID, value: game.id)
            } label: {
                Label(L("修改器"), systemImage: "slider.horizontal.3")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(L("打开独立「游戏修改器」窗口"))

            moreMenu
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(Color.tsumigeyaCanvas)
        .background {
            // 隐形快捷键触发器：⌘1 / ⌘2 / ⌘3 快速切换详情子页。
            HStack {
                Button("") { tab = .overview }.keyboardShortcut("1", modifiers: .command)
                Button("") { tab = .saves }.keyboardShortcut("2", modifiers: .command)
                Button("") { tab = .runtime }.keyboardShortcut("3", modifiers: .command)
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
    }

    // MARK: - 沉浸式 Hero 头部

    private var heroBanner: some View {
        let work = store.meta(for: game.id)?.work
        let title = store.displayTitle(for: game)
        let isRunning = store.runningGames[game.id] != nil

        return HStack(alignment: .bottom, spacing: 22) {
            GameArtwork(
                source: ArtworkSource(
                    url: store.artworkURL(for: game, preferPreview: false),
                    external: work?.isExternal == true,
                    title: title
                ),
                contentMode: .fill,
                isBlurred: store.isCoverBlurEnabled,
                showBlurBadge: true
            )
            .frame(width: 232, height: 174)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.32), radius: 18, y: 8)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(engineDisplayName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))

                    if let rj = work?.rj ?? lookup.rj, !rj.isEmpty, work?.isExternal != true {
                        Text(rj)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())
                    }

                    if isRunning {
                        HStack(spacing: 5) {
                            Circle().fill(Color.green).frame(width: 6, height: 6)
                            Text(L("正在游玩"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.green)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.14), in: Capsule())
                    }
                }

                Text(title)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .textSelection(.enabled)

                if let workTitle = work?.title, !workTitle.isEmpty, workTitle != title {
                    Text(workTitle)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }

                HStack(spacing: 10) {
                    if let circle = work?.circle, !circle.isEmpty {
                        if let onFilterByKeyword {
                            Button(circle) { onFilterByKeyword(circle) }
                                .buttonStyle(.plain)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(Color.tsumigeyaLink)
                                .help(L("按社团筛选游戏库"))
                        } else {
                            Text(circle).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                        }
                    }
                    if let release = work?.releaseDate, !release.isEmpty {
                        Text("·").foregroundStyle(.tertiary)
                        Text(release).font(.callout).foregroundStyle(.secondary)
                    }
                    if let langs = work?.languages, !langs.isEmpty {
                        Text("·").foregroundStyle(.tertiary)
                        Text(langs.map(shortLanguageName).joined(separator: " / "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let tags = work?.tags, !tags.isEmpty {
                    FlowLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(tags, id: \.self) { tag in
                            Button {
                                onFilterByKeyword?(tag)
                            } label: {
                                Text(tag)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(.ultraThinMaterial, in: Capsule())
                                    .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
                            }
                            .buttonStyle(.plain)
                            .disabled(onFilterByKeyword == nil)
                        }
                    }
                }

                if let stats = store.playStats[game.id], stats.sessions > 0 || stats.totalSeconds > 0 {
                    HStack(spacing: 8) {
                        Label(
                            String(format: L("已玩 %@"), PlayStatsStore.formatDuration(seconds: stats.totalSeconds)),
                            systemImage: "clock"
                        )
                        if let lastPlayed = PlayStatsStore.formatLastPlayed(stats.lastPlayedAt, locale: locale) {
                            Text("·").foregroundStyle(.tertiary)
                            Text(String(format: L("上次游玩 %@"), lastPlayed))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                heroActionRow
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 24)
        .padding(.top, 22)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            // 放入 background + GeometryReader：模糊氛围图严格服从 Hero 内容高度，
            // 不会在远程大图加载完成后把 Hero 撑高。
            GeometryReader { geo in
                ZStack {
                    RadialGradient(
                        colors: [
                            Color.primary.opacity(0.045),
                            Color.clear,
                        ],
                        center: .topLeading,
                        startRadius: 20,
                        endRadius: 520
                    )
                    if let url = store.artworkURL(for: game, preferPreview: true) {
                        CachedRemoteImage(
                            url: url,
                            contentMode: .fill,
                            external: work?.isExternal == true,
                            maxPixelSize: 640
                        )
                        .id(url)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .blur(radius: 48)
                        .scaleEffect(1.18)
                        .opacity(colorScheme == .dark ? 0.22 : 0.14)
                    }
                    // 顶底双端从 100% 画布底色羽化过渡，彻底消除顶栏与氛围图之间的生硬切缝。
                    LinearGradient(
                        stops: [
                            .init(color: Color.tsumigeyaCanvas, location: 0.0),
                            .init(color: Color.tsumigeyaCanvas.opacity(colorScheme == .dark ? 0.50 : 0.72), location: 0.45),
                            .init(color: Color.tsumigeyaCanvas.opacity(0.88), location: 0.82),
                            .init(color: Color.tsumigeyaCanvas, location: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            }
        }
    }

    private var heroActionRow: some View {
        HStack(spacing: 10) {
            primaryActionButton

            Button {
                store.revealInFinder(game: game)
            } label: {
                Label(L("访达"), systemImage: "folder")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .help(L("在访达中显示游戏目录"))

            if let onEdit {
                Button(action: onEdit) {
                    Label(L("编辑资料"), systemImage: "slider.horizontal.3")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - 上下文感知主按钮（运行中 / 缺引擎原地安装 / 开始游戏）

    private var runtimeFolder: String {
        store.effectiveRuntimeFolder(for: game.gameEngine)
    }

    private var isLaunchable: Bool {
        EngineRegistry.find(folder: game.gameEngine)?.launchable == true
    }

    private var needsRuntimeInstall: Bool {
        isLaunchable && !store.isEngineInstalled(game.gameEngine)
    }

    private var primaryActionButton: some View {
        let isRunning = store.runningGames[game.id] != nil
        let isStopping = store.stoppingGames.contains(game.id)
        let isInstalling = store.engineProgress[runtimeFolder] != nil

        return Group {
            if isInstalling {
                Button {
                    store.cancelEngineInstall(runtimeFolder)
                } label: {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L("正在安装引擎…"))
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
                }
                .buttonStyle(.plain)
            } else if needsRuntimeInstall && !isRunning {
                Button {
                    store.installEngine(runtimeFolder, force: false)
                } label: {
                    Label(
                        String(format: L("安装 %@"), runtimeDisplayName),
                        systemImage: "arrow.down.circle.fill"
                    )
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.tsumigeyaSecondaryLabel)
                    .frame(minWidth: 126)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.tsumigeyaSecondaryFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.tsumigeyaSecondaryBorder, lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                }
                .buttonStyle(.plain)
                .help(L("安装缺失的引擎运行时组件"))
            } else {
                Button {
                    if isRunning { store.stop(game: game) }
                    else { store.launch(game: game) }
                } label: {
                    Label(
                        isStopping ? L("正在停止…") : (isRunning ? L("停止游戏") : L("开始游戏")),
                        systemImage: isRunning ? "stop.fill" : "play.fill"
                    )
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(isRunning ? Color.white : Color.tsumigeyaPrimaryLabel)
                    .frame(minWidth: 112)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(
                        isRunning ? Color.red : Color.tsumigeyaPrimaryFill,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                    .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
                    .opacity(isStopping ? 0.55 : 1)
                }
                .buttonStyle(.plain)
                .disabled(isStopping)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var compactPrimaryButton: some View {
        let isRunning = store.runningGames[game.id] != nil
        let isStopping = store.stoppingGames.contains(game.id)
        return Button {
            if isRunning { store.stop(game: game) }
            else if needsRuntimeInstall { store.installEngine(runtimeFolder, force: false) }
            else { store.launch(game: game) }
        } label: {
            Label(
                isStopping ? L("停止中…") : (isRunning ? L("停止") : (needsRuntimeInstall ? L("安装引擎") : L("开始游戏"))),
                systemImage: isRunning ? "stop.fill" : (needsRuntimeInstall ? "arrow.down.circle" : "play.fill")
            )
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(
                isRunning
                    ? Color.white
                    : (needsRuntimeInstall ? Color.tsumigeyaSecondaryLabel : Color.tsumigeyaPrimaryLabel)
            )
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(
                isRunning
                    ? Color.red
                    : (needsRuntimeInstall ? Color.tsumigeyaSecondaryFill : Color.tsumigeyaPrimaryFill),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(needsRuntimeInstall && !isRunning ? Color.tsumigeyaSecondaryBorder : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(isStopping)
    }

    private var moreMenu: some View {
        Menu {
            Button(L("检查启动条件…")) { showsDiagnostics = true }
            if let onEdit {
                Button(L("编辑游戏…"), action: onEdit)
            }
            Divider()
            Button(L("重新定位游戏目录…")) { showsRelocation = true }
                .disabled(store.runningGames[game.id] != nil)
            Button(L("在访达中显示")) { store.revealInFinder(game: game) }
            Button(L("查找并关联作品…")) { store.beginManualRJ(gameId: game.id) }
            Divider()
            Button(L("从游戏库移除…"), role: .destructive) { store.confirmDelete(game: game) }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 24, height: 24)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L("更多游戏操作"))
        .help(L("更多游戏操作"))
    }

    // MARK: - 状态横幅（启动失败 / 安装进度 / 目录缺失 / NW.js 换版 / 多语言版本）

    @ViewBuilder
    private var banners: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let progress = store.engineProgress[runtimeFolder] {
                inlineInstallProgress(progress)
            }

            if let error = store.engineErrors[runtimeFolder] {
                bannerCard {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                }
            }

            if let failure = store.lastLaunchFailure[game.id] {
                bannerCard {
                    HStack(alignment: .top, spacing: 10) {
                        Label(failure, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button(L("检查启动条件")) { showsDiagnostics = true }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }

            if folderFacts?.exists == false {
                bannerCard {
                    HStack(spacing: 10) {
                        Label(L("游戏目录不存在，请从更多菜单重新定位。"), systemImage: "folder.badge.questionmark")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L("重新定位…")) { showsRelocation = true }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(store.runningGames[game.id] != nil)
                    }
                }
            }

            if let suggestion = store.nwjsSwitchSuggestions[game.id] {
                bannerCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(
                            String(format: L("%@ 似乎没能启动。可以换一个 NW.js 版本再试："), suggestion.current),
                            systemImage: "arrow.triangle.2.circlepath"
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            ForEach(suggestion.alternatives.prefix(3), id: \.self) { version in
                                Button(String(format: L("改用 %@ 启动"), version)) {
                                    store.relaunchWithNwjsVersion(gameID: game.id, version: version)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }

            languageVariantBanner
        }
    }

    private func inlineInstallProgress(_ progress: AppStore.EngineProgress) -> some View {
        bannerCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    switch progress {
                    case .step(let label):
                        Text(label).font(.caption).foregroundStyle(.secondary)
                    case .downloading(let name, let received, let total):
                        if let total, total > 0 {
                            let pct = Int(min(1.0, Double(received) / Double(total)) * 100)
                            Text("\(name)  \(pct)%").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text(String(format: L("%@  已下载 %@"), "\(name)", "\(ByteFormat.human(received))"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button(L("取消")) { store.cancelEngineInstall(runtimeFolder) }
                        .controlSize(.small)
                }
                switch progress {
                case .step:
                    ProgressView().progressViewStyle(.linear)
                case .downloading(_, let received, let total):
                    if let total, total > 0 {
                        ProgressView(value: min(1.0, Double(received) / Double(total)))
                            .progressViewStyle(.linear)
                    } else {
                        ProgressView().progressViewStyle(.linear)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var languageVariantBanner: some View {
        if store.settingBool(.languageSwitchPrompt),
           let facts = folderFacts,
           facts.preferenceMismatch == true {
            let others = facts.siblings
            let isRunning = store.runningGames[game.id] != nil
            bannerCard {
                VStack(alignment: .leading, spacing: 8) {
                    Label(
                        String(format: L("这一版不是你的偏好语言（%@）。"),
                               LanguageVariant.languageName(of: (facts.folder as NSString).lastPathComponent)),
                        systemImage: "character.bubble"
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)

                    if !others.isEmpty {
                        Text(String(format: L("同一作品的其它语言版本：%@"),
                                    others.map { ($0.folder as NSString).lastPathComponent }.joined(separator: "、")))
                            .font(.caption)
                            .foregroundStyle(.tertiary)

                        FlowLayout(spacing: 8, lineSpacing: 6) {
                            ForEach(others, id: \.folder) { sibling in
                                let name = (sibling.folder as NSString).lastPathComponent
                                HStack(spacing: 4) {
                                    Button(String(format: L("切换到 %@"), name)) {
                                        switchToSiblingFolder(sibling.folder)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(isRunning)

                                    Button {
                                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: sibling.folder)
                                    } label: {
                                        Image(systemName: "folder")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help(L("在访达中打开"))
                                }
                            }
                        }
                    }

                    Text(L("可在「设置 → 语言」调整首选与次选语言，或关闭这个提示。"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private func switchToSiblingFolder(_ folder: String) {
        do {
            let inspected = try store.inspectGameFolder(folder)
            guard inspected.engine == game.gameEngine else {
                store.operationError = L("所选目录的引擎与原记录不同，请手动重新定位。")
                return
            }
            if !store.relocateGame(game, folder: inspected.folder) {
                store.operationError = store.lastAddGameError
            }
        } catch {
            store.operationError = String(format: L("无法使用此目录：%@"), "\(error)")
        }
    }

    private func bannerCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
    }

    // MARK: - 主体子页

    @ViewBuilder
    private func bodyContent(for section: DetailTab) -> some View {
        switch section {
        case .overview:
            overviewSection
        case .saves:
            SaveSection(game: game)
        case .runtime:
            runtimeSection
        }
    }

    private var overviewSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            inlineCategoryBar

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(L("作品信息"))
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    dlsiteActions
                }

                if store.fetchingMeta.contains(game.id) {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(L("正在更新作品信息…")).font(.caption).foregroundStyle(.secondary)
                        Button(L("取消")) { store.cancelLookup(gameId: game.id) }.controlSize(.small)
                    }
                }
                if let error = store.metaError[game.id] {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                    Text(L("原有作品信息未更改，可重试刷新或重新查找作品。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let notice = store.metaNotice[game.id] {
                    Label(notice, systemImage: "checkmark.circle").font(.caption).foregroundStyle(.secondary)
                }

                if let meta = store.meta(for: game.id) {
                    DLsiteWorkInfo(
                        work: meta.work,
                        onSelectTag: onFilterByKeyword,
                        onSelectCircle: onFilterByKeyword,
                        compactHeader: true
                    )
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(noMetaHint)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Button(L("查找并关联作品…")) { store.beginManualRJ(gameId: game.id) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(store.fetchingMeta.contains(game.id))
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
                }
            }
        }
    }

    private var inlineCategoryBar: some View {
        let assignedIDs = store.assignments[game.id] ?? []
        let assignedDefs = Categories.ordered(store.categories).filter { assignedIDs.contains($0.id) }
        return HStack(spacing: 8) {
            Text(L("分类"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(assignedDefs, id: \.id) { pair in
                    HStack(spacing: 4) {
                        Text(pair.def.displayName)
                            .font(.caption)
                        Button {
                            store.setCategoryMembership(gameId: game.id, categoryId: pair.id, member: false)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(format: L("移出%@"), pair.def.displayName))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.tsumigeyaLink.opacity(0.16), in: Capsule())
                    .foregroundStyle(Color.tsumigeyaLink)
                }

                Menu {
                    ForEach(Categories.ordered(store.categories), id: \.id) { pair in
                        let member = assignedIDs.contains(pair.id)
                        Button {
                            store.setCategoryMembership(gameId: game.id, categoryId: pair.id, member: !member)
                        } label: {
                            HStack {
                                Text(pair.def.displayName)
                                if member { Image(systemName: "checkmark") }
                            }
                        }
                    }
                    if !store.categories.isEmpty { Divider() }
                    Button(L("新建分类…")) { store.beginCreateCategory() }
                } label: {
                    Label(L("归类"), systemImage: "plus")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.tsumigeyaSurface, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            Spacer(minLength: 0)
        }
    }

    private var noMetaHint: String {
        guard let step = lookup.step else {
            return L("可通过「查找作品」关联作品信息。")
        }
        switch step {
        case .byRJ(let rj):
            return String(format: L("检测到 RJ 号 %@。点「查找作品」可预览并关联作品信息。"), "\(rj)")
        case .byKeyword(let keyword):
            return String(format: L("路径里没有 RJ 号，可以按名字搜索「%@」，"), "\(keyword)")
                + L("从结果里选一个作品。")
        case .manual:
            return L("路径里没有 RJ 号，标题也没法当关键词。请手动输入 RJ（")
                + L("从 DLsite 作品页地址里找 product_id/RJ…）。")
        }
    }

    @ViewBuilder
    private var dlsiteActions: some View {
        let busy = store.fetchingMeta.contains(game.id)
        if let meta = store.meta(for: game.id) {
            if !meta.work.isExternal {
                Button(L("刷新信息")) {
                    store.fetchMeta(gameId: game.id, rj: meta.work.rj, refresh: true, category: meta.work.category)
                }
                .controlSize(.small)
                .disabled(busy)
            }
            Button(meta.work.isExternal ? L("补全／更换资料…") : L("更换关联…")) {
                store.beginManualRJ(gameId: game.id)
            }
            .controlSize(.small)
            .disabled(busy)
        } else {
            Button(L("查找作品…")) { store.beginManualRJ(gameId: game.id) }
                .controlSize(.small)
                .disabled(busy)
        }
    }

    // MARK: - 启动配置（行内可调引擎参数）

    private var runtimeSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("运行环境")).font(.headline)
                    Text(String(format: L("此游戏使用 %@。常用启动参数可直接在此调整，无需打开完整编辑窗口。"), "\(engineDisplayName)"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
                HStack(spacing: 8) {
                    Button(L("检查启动条件…")) { showsDiagnostics = true }
                        .buttonStyle(.bordered)
                    if let onManageEngines {
                        Button(L("管理引擎"), action: onManageEngines)
                            .buttonStyle(.bordered)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    Text(L("路径"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(width: 48, alignment: .leading)
                    Text(game.gamePath)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                    Spacer()
                    Button(L("重新定位…")) { showsRelocation = true }
                        .controlSize(.small)
                        .disabled(store.runningGames[game.id] != nil)
                    Button(L("访达")) { store.revealInFinder(game: game) }
                        .controlSize(.small)
                }
                if let pid = store.runningGames[game.id] {
                    HStack(spacing: 12) {
                        Text(L("进程"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .leading)
                        Text(String(format: L("运行中（pid %@）"), "\(pid)"))
                            .font(.callout)
                            .foregroundStyle(.green)
                    }
                }
            }
            .padding(14)
            .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

            if game.gameEngine == "wine" {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Button(L("Windows 环境设置…")) { store.configureWine(game: game) }
                            .disabled(store.runningGames[game.id] != nil)
                        Text(L("可调整 Windows 版本、显示、音频及 DLL 设置。"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text(L("Wine 不是安全沙盒，只运行可信来源的程序。游戏可能把存档保存在游戏目录或独立 Windows 环境中；无法自动定位时请手动指定。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            inlineEngineArgsCard
        }
    }

    private var inlineArgsDirty: Bool {
        inlineArgs != (game.gameArgs ?? [:])
    }

    @ViewBuilder
    private var inlineEngineArgsCard: some View {
        let manifest = store.manifest(for: game.gameEngine)
        if let manifest, !manifest.gameArgs.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text(L("引擎参数"))
                        .font(.headline)
                    Spacer()
                    if inlineArgsDirty {
                        Text(L("有未保存的改动"))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if inlineArgsSaved {
                        Label(L("已保存"), systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                    Button(L("还原")) {
                        inlineArgs = game.gameArgs ?? [:]
                        inlineArgsError = nil
                    }
                    .controlSize(.small)
                    .disabled(!inlineArgsDirty)

                    Button(L("保存参数")) {
                        saveInlineArgs()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!inlineArgsDirty)
                }

                if let inlineArgsError {
                    Label(inlineArgsError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                VStack(alignment: .leading, spacing: 10) {
                    if game.gameEngine == "wine" {
                        HStack {
                            Button(L("选择 Windows 启动文件…")) {
                                pickWineExecutable()
                            }
                            .disabled(store.runningGames[game.id] != nil)
                            Spacer()
                        }
                    }
                    MkxpzPerformanceHintView(engine: game.gameEngine, gameArgs: inlineArgs)
                    ForEach(manifest.orderedGameArgs, id: \.name) { pair in
                        EngineArgRow(
                            name: pair.name,
                            def: pair.def,
                            engine: game.gameEngine,
                            value: Binding(
                                get: { EngineArgs.value(for: pair.name, in: inlineArgs, schema: pair.def) },
                                set: { newValue in
                                    if let v = newValue { inlineArgs[pair.name] = v }
                                    else { inlineArgs.removeValue(forKey: pair.name) }
                                }
                            ),
                            availableVersions: store.availableVersions(for: pair.def, engine: game.gameEngine)
                        )
                    }
                }
                .padding(14)
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
            }
        } else {
            readOnlyEngineArgsTable(manifest: manifest)
        }
    }

    @ViewBuilder
    private func readOnlyEngineArgsTable(manifest: Manifest?) -> some View {
        let args = game.gameArgs ?? [:]
        if !args.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("引擎参数"))
                    .font(.headline)
                VStack(spacing: 0) {
                    ForEach(Array(args.keys.sorted().enumerated()), id: \.element) { idx, key in
                        if idx > 0 { Divider().padding(.leading, 10) }
                        HStack(alignment: .top, spacing: 10) {
                            Text(EngineArgsLabels.label(
                                engine: game.gameEngine, key: key,
                                manifestLabel: manifest?.gameArgs[key]?.label
                            ))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 132, alignment: .leading)
                            Text(describe(args[key]!))
                                .font(.system(size: 12))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                    }
                }
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
            }
        }
    }

    private func syncInlineArgsIfNeeded(force: Bool) {
        guard force || inlineArgsLoadedFor != game.id else { return }
        inlineArgs = game.gameArgs ?? [:]
        inlineArgsLoadedFor = game.id
        inlineArgsError = nil
    }

    private func saveInlineArgs() {
        inlineArgsError = nil
        guard store.updateGame(id: game.id, title: game.gameTitle, engine: game.gameEngine, gameArgs: inlineArgs) else {
            inlineArgsError = store.lastAddGameError ?? L("保存失败")
            return
        }
        inlineSavedTask?.cancel()
        withAnimation(.easeInOut(duration: 0.15)) { inlineArgsSaved = true }
        inlineSavedTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.15)) { inlineArgsSaved = false }
        }
    }

    private func pickWineExecutable() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: DetectPath.gameDirForFiles(game.gamePath))
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            guard WineRuntime.isExecutable(url.path) else {
                inlineArgsError = L("请选择有效的 Windows EXE。")
                return
            }
            inlineArgs["executable"] = .string(url.path)
        }
    }

    private func describe(_ value: JSONValue) -> String {
        switch value {
        case .null: return L("（空）")
        case .bool(let b): return b ? L("开") : L("关")
        case .int(let i): return "\(i)"
        case .double(let d): return "\(d)"
        case .string(let s): return s.isEmpty ? L("（空）") : s
        case .array(let items):
            if items.isEmpty { return L("（空）") }
            return items.compactMap { $0.stringValue }.joined(separator: ", ")
        case .object:
            return L("（对象）")
        }
    }

    private var engineDisplayName: String {
        EngineRegistry.find(folder: game.gameEngine)?.name ?? game.gameEngine
    }

    private var runtimeDisplayName: String {
        EngineRegistry.find(folder: runtimeFolder)?.name ?? runtimeFolder
    }

    private func shortLanguageName(_ code: String) -> String {
        ["JPN": L("日语"), "ENG": L("英语"), "CHI_HANS": L("简中"), "CHI_HANT": L("繁中"),
         "CHI": L("中文"), "KO_KR": L("韩语")][code] ?? code
    }
}
