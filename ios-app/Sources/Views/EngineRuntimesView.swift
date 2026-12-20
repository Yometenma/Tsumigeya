import SwiftUI
import TsumigeyaCore

struct EngineRuntimesView: View {
    @Bindable var store: IOSAppStore

    private enum Filter: String, CaseIterable, Identifiable {
        case all
        case ready
        case optional
        case unsupported

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return L("全部")
            case .ready: return L("已就绪")
            case .optional: return L("待安装")
            case .unsupported: return L("仅管理")
            }
        }
    }

    @State private var activeFilter: Filter = .all

    private var readyRuntimeCount: Int {
        var count = 3
        if store.isEasyRPGInstalled { count += 1 }
        if store.isRenPyWebInstalled { count += 1 }
        if store.isRuffleWebInstalled { count += 1 }
        count += store.installedGodotWebSlots.count
        count += NativeEngineKind.allCases.filter { NativeRuntimeBridge.isLinked($0) }.count
        return count
    }

    private var totalSupportedRuntimeCount: Int {
        6 + GodotWebRuntimeSlot.allCases.count + NativeEngineKind.allCases.count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    overviewCard
                    filterBar

                    if activeFilter == .all || activeFilter == .ready {
                        runtimeSection(
                            title: L("开箱即用"),
                            subtitle: L("已内置，导入作品后可直接启动")
                        ) {
                            RuntimeCard(
                                icon: "gamecontroller.fill",
                                iconTint: IOSTheme.accent,
                                title: "RPG Maker MV / MZ",
                                subtitle: L("内置 Web 引擎"),
                                description: L("直接运行标准 Web 工程，支持与桌面端存档互通。"),
                                badge: IOSStatusBadge(text: L("就绪"), icon: "checkmark.circle.fill", tone: .ready),
                                capabilities: [L("存档互通"), L("实时翻译"), L("修改器"), L("触屏控制")],
                                libraryCount: store.gameCount(forCanonicalEngines: ["nwjs"])
                            )

                            RuntimeCard(
                                icon: "text.bubble.fill",
                                iconTint: .indigo,
                                title: "TyranoScript",
                                subtitle: L("内置 Web 引擎"),
                                description: L("支持运行 Tyrano 网页版作品与 Electron app.asar 原包。"),
                                badge: IOSStatusBadge(text: L("就绪"), icon: "checkmark.circle.fill", tone: .ready),
                                capabilities: [L("实时翻译"), L("修改器"), L("触屏控制")],
                                libraryCount: store.gameCount(forCanonicalEngines: ["tyrano"])
                            )

                            RuntimeCard(
                                icon: "globe",
                                iconTint: .teal,
                                title: "HTML5 / Web",
                                subtitle: "Ren'Py Web · Godot Web",
                                description: L("包含 index.html 的网页导出作品可直接启动。"),
                                badge: IOSStatusBadge(text: L("就绪"), icon: "checkmark.circle.fill", tone: .ready),
                                capabilities: [L("实时翻译"), L("触屏控制")],
                                libraryCount: store.gameCount(forCanonicalEngines: ["renpy", "godot"])
                            )
                        }
                    }

                    let showEasyRPG = activeFilter == .all
                        || (activeFilter == .ready && store.isEasyRPGInstalled)
                        || (activeFilter == .optional && !store.isEasyRPGInstalled)
                    let showRenPyWeb = activeFilter == .all
                        || (activeFilter == .ready && store.isRenPyWebInstalled)
                        || (activeFilter == .optional && !store.isRenPyWebInstalled)
                    let showRuffleWeb = activeFilter == .all
                        || (activeFilter == .ready && store.isRuffleWebInstalled)
                        || (activeFilter == .optional && !store.isRuffleWebInstalled)
                    let visibleGodotSlots = GodotWebRuntimeSlot.allCases.filter { slot in
                        let installed = store.isGodotWebInstalled(slot)
                        switch activeFilter {
                        case .all: return true
                        case .ready: return installed
                        case .optional: return !installed
                        case .unsupported: return false
                        }
                    }

                    if showEasyRPG || showRenPyWeb || showRuffleWeb || !visibleGodotSlots.isEmpty {
                        runtimeSection(
                            title: L("按需下载"),
                            subtitle: L("首次使用对应作品前下载一次即可")
                        ) {
                            if showEasyRPG {
                                easyRPGCard
                            }
                            if showRenPyWeb {
                                renPyWebCard
                            }
                            if showRuffleWeb {
                                ruffleWebCard
                            }
                            ForEach(visibleGodotSlots) { slot in
                                godotWebCard(for: slot)
                            }
                        }
                    }

                    let visibleNativeKinds = NativeEngineKind.allCases.filter { kind in
                        let linked = NativeRuntimeBridge.isLinked(kind)
                        switch activeFilter {
                        case .all: return true
                        case .ready: return linked
                        case .optional: return !linked
                        case .unsupported: return false
                        }
                    }

                    if !visibleNativeKinds.isEmpty {
                        runtimeSection(
                            title: L("原生引擎扩展"),
                            subtitle: L("随安装包集成的原生渲染内核")
                        ) {
                            ForEach(visibleNativeKinds) { kind in
                                nativeCard(for: kind)
                            }
                        }
                    }

                    if activeFilter == .all || activeFilter == .unsupported {
                        runtimeSection(
                            title: L("仅支持入库与备份"),
                            subtitle: L("受系统限制无法在 iOS 启动，但可管理资料与存档")
                        ) {
                            RuntimeCard(
                                icon: "archivebox",
                                iconTint: .secondary,
                                title: "Wine",
                                subtitle: "Windows .exe",
                                description: L("iOS 沙盒与系统机制不支持运行 Windows 可执行文件。"),
                                badge: IOSStatusBadge(text: L("仅管理"), icon: "folder", tone: .unsupported),
                                capabilities: [L("元数据"), L("存档备份")],
                                libraryCount: store.gameCount(forCanonicalEngines: ["wine"]),
                                dimmed: true
                            )

                            RuntimeCard(
                                icon: "desktopcomputer",
                                iconTint: .secondary,
                                title: L("桌面原包引擎"),
                                subtitle: "Siglus",
                                description: L("可整理封面、标签与备份存档，需在桌面端启动原包。"),
                                badge: IOSStatusBadge(text: L("仅管理"), icon: "folder", tone: .unsupported),
                                capabilities: [L("元数据"), L("存档备份")],
                                libraryCount: store.gameCount(forCanonicalEngines: ["siglus"]),
                                dimmed: true
                            )
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(IOSTheme.pageBackground)
            .navigationTitle(L("运行库"))
            .refreshable {
                await store.refreshRuntimeStatuses()
            }
        }
    }

    private var overviewCard: some View {
        HStack(spacing: 14) {
            statTile(
                title: L("已就绪引擎"),
                value: "\(readyRuntimeCount) / \(totalSupportedRuntimeCount)",
                icon: "checkmark.seal.fill",
                tint: .green
            )

            Divider()
                .frame(height: 36)

            statTile(
                title: L("可运行作品"),
                value: store.games.isEmpty ? "0" : "\(store.launchableGameCount) / \(store.games.count)",
                icon: "play.circle.fill",
                tint: IOSTheme.accent
            )
        }
        .padding(14)
        .background(IOSTheme.cardBackground, in: RoundedRectangle(cornerRadius: IOSTheme.cardCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: IOSTheme.cardCornerRadius)
                .strokeBorder(IOSTheme.borderColor, lineWidth: 0.75)
        )
    }

    private func statTile(title: String, value: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.primary)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Filter.allCases) { filter in
                    let selected = activeFilter == filter
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            activeFilter = filter
                        }
                    } label: {
                        Text(filter.title)
                            .font(.subheadline.weight(selected ? .semibold : .regular))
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
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func runtimeSection<Content: View>(
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 2)

            VStack(spacing: 10) {
                content()
            }
        }
    }

    private var easyRPGCard: some View {
        RuntimeCard(
            icon: "shippingbox.fill",
            iconTint: .blue,
            title: "EasyRPG",
            subtitle: "RPG Maker 2000 / 2003",
            description: L("官方 WebAssembly 运行时，用于游玩 RPG Maker 2000 与 2003 作品。"),
            badge: store.isEasyRPGInstalled
                ? IOSStatusBadge(text: L("就绪"), icon: "checkmark.circle.fill", tone: .ready)
                : IOSStatusBadge(text: L("需下载"), icon: "arrow.down.circle", tone: .downloadable),
            capabilities: [L("存档修改"), L("触屏控制")],
            libraryCount: store.gameCount(forCanonicalEngines: ["easyrpg"])
        ) {
            Divider()
                .padding(.vertical, 2)

            if store.isDownloadingEasyRPG {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L("正在下载 EasyRPG 运行时…"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int((store.easyRPGDownloadProgress * 100).rounded()))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    ProgressView(value: store.easyRPGDownloadProgress)
                        .tint(IOSTheme.accent)
                }
            } else if store.isEasyRPGInstalled {
                HStack {
                    Text(L("已缓存到本地，可离线运行"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(role: .destructive) {
                        Task { await store.removeEasyRPGRuntime() }
                    } label: {
                        Label(L("清理缓存"), systemImage: "trash")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else {
                Button {
                    Task { await store.downloadEasyRPGRuntime() }
                } label: {
                    Label(L("下载 EasyRPG 运行时"), systemImage: "arrow.down.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var renPyWebCard: some View {
        RuntimeCard(
            icon: "book.pages.fill",
            iconTint: .pink,
            title: "Ren'Py",
            subtitle: "Ren'Py \(RenPyWebRuntimeManager.runtimeVersion) (WASM)",
            description: L("官方 WebAssembly 运行时，支持直接在手机上运行桌面原包 Ren'Py 作品。"),
            badge: store.isRenPyWebInstalled
                ? IOSStatusBadge(text: L("就绪"), icon: "checkmark.circle.fill", tone: .ready)
                : IOSStatusBadge(text: L("需下载"), icon: "arrow.down.circle", tone: .downloadable),
            capabilities: [L("桌面原包直跑"), L("触屏控制")],
            libraryCount: store.gameCount(forCanonicalEngines: ["renpy"])
        ) {
            Divider()
                .padding(.vertical, 2)

            if store.isDownloadingRenPyWeb {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L("正在下载 Ren'Py 运行时…"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int((store.renPyWebDownloadProgress * 100).rounded()))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    ProgressView(value: store.renPyWebDownloadProgress)
                        .tint(IOSTheme.accent)
                }
            } else if store.isRenPyWebInstalled {
                HStack {
                    Text(L("已缓存到本地，可离线运行"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(role: .destructive) {
                        Task { await store.removeRenPyWebRuntime() }
                    } label: {
                        Label(L("清理缓存"), systemImage: "trash")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else {
                Button {
                    Task { await store.downloadRenPyWebRuntime() }
                } label: {
                    Label(L("下载 Ren'Py 运行时"), systemImage: "arrow.down.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var ruffleWebCard: some View {
        RuntimeCard(
            icon: "bolt.circle.fill",
            iconTint: .orange,
            title: "Ruffle (Flash)",
            subtitle: "Adobe Flash .swf (WASM)",
            description: L("开源 Flash 模拟器 WebAssembly 版，支持运行经典 .swf 同人作品。"),
            badge: store.isRuffleWebInstalled
                ? IOSStatusBadge(text: L("就绪"), icon: "checkmark.circle.fill", tone: .ready)
                : IOSStatusBadge(text: L("需下载"), icon: "arrow.down.circle", tone: .downloadable),
            capabilities: [L("SWF 直跑"), L("触屏控制")],
            libraryCount: store.gameCount(forCanonicalEngines: ["ruffle"])
        ) {
            Divider()
                .padding(.vertical, 2)

            if store.isDownloadingRuffleWeb {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L("正在下载 Ruffle 运行时…"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int((store.ruffleWebDownloadProgress * 100).rounded()))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    ProgressView(value: store.ruffleWebDownloadProgress)
                        .tint(IOSTheme.accent)
                }
            } else if store.isRuffleWebInstalled {
                HStack {
                    Text(L("已缓存到本地，可离线运行"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(role: .destructive) {
                        Task { await store.removeRuffleWebRuntime() }
                    } label: {
                        Label(L("清理缓存"), systemImage: "trash")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else {
                Button {
                    Task { await store.downloadRuffleWebRuntime() }
                } label: {
                    Label(L("下载 Ruffle 运行时"), systemImage: "arrow.down.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func godotWebCard(for slot: GodotWebRuntimeSlot) -> some View {
        let installed = store.isGodotWebInstalled(slot)
        let isDownloading = store.downloadingGodotWebSlot == slot
        return RuntimeCard(
            icon: "cube.fill",
            iconTint: slot == .godot4 ? .cyan : .mint,
            title: slot.displayName,
            subtitle: "Godot \(slot.versionTag)",
            description: L("仅按需提取官方 WebAssembly 模板，支持直接加载桌面原包 .pck 或内嵌 .exe。"),
            badge: installed
                ? IOSStatusBadge(text: L("就绪"), icon: "checkmark.circle.fill", tone: .ready)
                : IOSStatusBadge(text: L("需下载"), icon: "arrow.down.circle", tone: .downloadable),
            capabilities: [L("桌面原包直跑"), L("触屏控制")],
            libraryCount: store.gameCount(forCanonicalEngines: ["godot"])
        ) {
            Divider()
                .padding(.vertical, 2)

            if isDownloading {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L("正在下载 %@ 运行时…", slot.displayName))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int((store.godotWebDownloadProgress * 100).rounded()))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    ProgressView(value: store.godotWebDownloadProgress)
                        .tint(IOSTheme.accent)
                }
            } else if installed {
                HStack {
                    Text(L("已缓存到本地，可离线运行"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(role: .destructive) {
                        Task { await store.removeGodotWebRuntime(slot) }
                    } label: {
                        Label(L("清理缓存"), systemImage: "trash")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else {
                Button {
                    Task { await store.downloadGodotWebRuntime(slot) }
                } label: {
                    Label(L("下载 %@ 运行时", slot.displayName), systemImage: "arrow.down.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.downloadingGodotWebSlot != nil)
            }
        }
    }

    private func nativeCard(for kind: NativeEngineKind) -> some View {
        let linked = NativeRuntimeBridge.isLinked(kind)
        let capabilities: [String] = switch kind {
        case .mkxpz: [L("原生渲染"), L("实时修改器")]
        case .onscripter: [L("原生渲染"), L("存档修改")]
        case .krkrsdl2: [L("原生渲染")]
        }

        return RuntimeCard(
            icon: "cpu.fill",
            iconTint: linked ? .orange : .secondary,
            title: kind.shortName,
            subtitle: kind.subtitle,
            description: linked
                ? L("当前安装包已集成，可直接启动对应作品。")
                : L("当前安装包暂未集成，待后续版本直接内置。"),
            badge: linked
                ? IOSStatusBadge(text: L("就绪"), icon: "checkmark.circle.fill", tone: .ready)
                : IOSStatusBadge(text: L("未内置"), icon: "clock", tone: .neutral),
            capabilities: capabilities,
            libraryCount: store.gameCount(forCanonicalEngines: [kind.canonicalEngineID]),
            dimmed: !linked
        )
    }
}

private struct RuntimeCard<Footer: View>: View {
    let icon: String
    let iconTint: Color
    let title: String
    let subtitle: String
    let description: String
    let badge: IOSStatusBadge
    let capabilities: [String]
    let libraryCount: Int
    var dimmed: Bool = false
    @ViewBuilder var footer: () -> Footer

    init(
        icon: String,
        iconTint: Color,
        title: String,
        subtitle: String,
        description: String,
        badge: IOSStatusBadge,
        capabilities: [String],
        libraryCount: Int,
        dimmed: Bool = false,
        @ViewBuilder footer: @escaping () -> Footer = { EmptyView() }
    ) {
        self.icon = icon
        self.iconTint = iconTint
        self.title = title
        self.subtitle = subtitle
        self.description = description
        self.badge = badge
        self.capabilities = capabilities
        self.libraryCount = libraryCount
        self.dimmed = dimmed
        self.footer = footer
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.headline)
                    .foregroundStyle(iconTint)
                    .frame(width: 38, height: 38)
                    .background(iconTint.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(dimmed ? .secondary : .primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)
                badge
            }

            Text(description)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

            if !capabilities.isEmpty || libraryCount > 0 {
                IOSFlowLayout(spacing: 6, lineSpacing: 6) {
                    if libraryCount > 0 {
                        Label(L("库中 %lld 款", Int64(libraryCount)), systemImage: "books.vertical.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(IOSTheme.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(IOSTheme.accent.opacity(0.12), in: Capsule())
                    }
                    ForEach(capabilities, id: \.self) { cap in
                        Text(cap)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(IOSTheme.subtleFill, in: Capsule())
                    }
                }
            }

            footer()
        }
        .padding(14)
        .background(IOSTheme.cardBackground, in: RoundedRectangle(cornerRadius: IOSTheme.cardCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: IOSTheme.cardCornerRadius)
                .strokeBorder(IOSTheme.borderColor, lineWidth: 0.75)
        )
    }
}
