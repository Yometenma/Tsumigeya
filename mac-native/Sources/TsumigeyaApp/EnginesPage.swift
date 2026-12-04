// 引擎管理页：以分层卡片直观展示可用运行组件、库中在用数量与能力概览，
// 支持一键安装、进度追踪、多版本管理（NW.js）与安全卸载。
import SwiftUI
import TsumigeyaCore

struct EnginesPage: View {
    @Environment(AppStore.self) private var store: AppStore
    @Environment(\.colorScheme) private var colorScheme
    var sidebarVisible: Bool = true
    var onToggleSidebar: (() -> Void)? = nil

    enum EngineFilter: String, CaseIterable, Identifiable {
        case all, inLibrary, installed, notInstalled
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return L("全部")
            case .inLibrary: return L("库中在用")
            case .installed: return L("已就绪")
            case .notInstalled: return L("未安装")
            }
        }
    }

    @State private var filter: EngineFilter = .all

    private var launchableEntries: [EngineStatus.Entry] {
        store.engineEntries.filter { $0.definition.launchable }
    }

    private var filteredEntries: [EngineStatus.Entry] {
        let base = launchableEntries.filter { entry in
            switch filter {
            case .all: return true
            case .inLibrary: return store.gameCount(usingEngine: entry.id) > 0
            case .installed: return entry.installed
            case .notInstalled: return !entry.installed
            }
        }
        // 库中在用的引擎排在前面，方便玩家优先看到当前游戏库需要的组件。
        return base.sorted { lhs, rhs in
            let lc = store.gameCount(usingEngine: lhs.id)
            let rc = store.gameCount(usingEngine: rhs.id)
            if (lc > 0) != (rc > 0) { return lc > 0 }
            if lc != rc { return lc > rc }
            return false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topBar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if filteredEntries.isEmpty {
                        emptyStateCard
                    } else {
                        ForEach(filteredEntries) { entry in
                            EngineRow(entry: entry)
                        }
                    }
                }
                .frame(maxWidth: 880, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
            .scrollIndicators(.automatic)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.tsumigeyaCanvas)
        .task {
            store.refreshInstalledEngines()
            store.refreshEngineEntries()
        }
    }

    // MARK: - 吸顶顶栏与状态筛选

    private var topBar: some View {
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

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(L("引擎管理"))
                        .font(.system(size: 16, weight: .bold))
                    Text(String(format: L("已就绪 %@ / %@"),
                                "\(EngineStatus.installedCount(store.engineEntries))",
                                "\(EngineRegistry.launchable.count)"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.tsumigeyaSurface, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
                }
                Text(L("只需安装你游戏库里用到的运行组件，无需全部安装。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            HStack(spacing: 2) {
                ForEach(EngineFilter.allCases) { item in
                    let selected = filter == item
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            filter = item
                        }
                    } label: {
                        Text(item.title)
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(selected ? .primary : .secondary)
                            .padding(.horizontal, 11)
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
            .fixedSize(horizontal: true, vertical: false)
            .padding(3)
            .background(
                colorScheme == .dark ? Color(white: 0.12) : Color.black.opacity(0.055),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.tsumigeyaBorder, lineWidth: 0.75)
            )
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(Color.tsumigeyaTopBar)
    }

    private var emptyStateCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.seal")
                .font(.system(size: 24))
                .foregroundStyle(.secondary)
            Text(L("当前筛选下没有引擎组件"))
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            Button(L("查看全部引擎")) {
                filter = .all
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }
}

// MARK: - 单个引擎卡片

struct EngineRow: View {
    let entry: EngineStatus.Entry
    @Environment(AppStore.self) private var store: AppStore
    @State private var confirmsUninstall = false
    @State private var showsNwjsVersions = false

    private var gameCount: Int { store.gameCount(usingEngine: entry.id) }
    private var isInstalling: Bool { store.engineProgress[entry.id] != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(badgeBackground)
                        .frame(width: 36, height: 36)
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(badgeBorder)
                        )
                    if isInstalling {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: badgeIcon)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(badgeForeground)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(entry.definition.name)
                            .font(.system(size: 14.5, weight: .semibold))

                        if gameCount > 0 {
                            Text(String(format: L("库中 %@ 款"), "\(gameCount)"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.tsumigeyaLink)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.tsumigeyaLink.opacity(0.14), in: Capsule())
                        }
                    }

                    let capabilities = EngineCapabilities.forEngine(entry.id)
                    Text(capabilities.launch)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 10)

                actionArea
            }

            let capabilities = EngineCapabilities.forEngine(entry.id)
            FlowLayout(spacing: 8, lineSpacing: 6) {
                capabilityChip(icon: "character.bubble", label: String(format: L("翻译：%@"), "\(capabilities.translation)"))
                capabilityChip(icon: "slider.horizontal.3", label: String(format: L("修改器：%@"), "\(capabilities.cheats)"))
            }

            if let warning = entry.warning {
                warningView(warning)
            }

            if let error = store.engineErrors[entry.id] {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.orange.opacity(0.22)))
            }

            if let progress = store.engineProgress[entry.id] {
                progressView(progress)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
        .alert(L("移除引擎组件？"), isPresented: $confirmsUninstall) {
            Button(L("卸载"), role: .destructive) { store.uninstallEngine(entry.id) }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(String(format: L("使用 %@ 的游戏将暂时无法启动。游戏文件和存档不会删除，之后可重新安装。"), "\(entry.definition.name)"))
        }
        .sheet(isPresented: $showsNwjsVersions) {
            NwjsVersionsSheet()
                .environment(store)
        }
    }

    private func capabilityChip(icon: String, label: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
    }

    // MARK: - 徽章样式

    private var badgeIcon: String {
        if entry.installed { return "checkmark.circle.fill" }
        if EngineStatus.reusesRuntime(of: entry.definition) != nil { return "link" }
        return "arrow.down.circle"
    }

    private var badgeForeground: Color {
        if entry.installed { return .green }
        if gameCount > 0 { return .orange }
        return .secondary
    }

    private var badgeBackground: Color {
        if entry.installed { return Color.green.opacity(0.14) }
        if gameCount > 0 { return Color.orange.opacity(0.14) }
        return Color.tsumigeyaSurface
    }

    private var badgeBorder: Color {
        if entry.installed { return Color.green.opacity(0.35) }
        if gameCount > 0 { return Color.orange.opacity(0.35) }
        return Color.tsumigeyaBorder
    }

    // MARK: - 右侧操作区

    @ViewBuilder
    private var actionArea: some View {
        if !entry.definition.launchable {
            Text(L("需要 Windows 兼容层"))
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if let reused = EngineStatus.reusesRuntime(of: entry.definition) {
            let name = EngineRegistry.find(folder: reused)?.name ?? reused
            HStack(spacing: 5) {
                Circle()
                    .fill(entry.installed ? Color.green : Color.tsumigeyaCaution)
                    .frame(width: 6, height: 6)
                Text(String(format: L("复用 %@"), "\(name)"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(entry.installed ? .green : .secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                entry.installed ? Color.green.opacity(0.12) : Color.tsumigeyaSurface,
                in: Capsule()
            )
            .overlay(Capsule().strokeBorder(entry.installed ? Color.clear : Color.tsumigeyaBorder))
        } else if isInstalling {
            Button(L("取消")) {
                store.cancelEngineInstall(entry.id)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        } else if entry.installed {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle().fill(Color.green).frame(width: 6, height: 6)
                    Text(L("已就绪"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.green.opacity(0.12), in: Capsule())

                if entry.id == "nwjs" {
                    Button(L("多版本…")) { showsNwjsVersions = true }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(L("安装其它 NW.js 版本以兼容老游戏"))
                }

                Menu {
                    Button(L("重新安装")) { store.installEngine(entry.id, force: true) }
                    if entry.id == "nwjs" {
                        Button(L("安装其它版本…")) { showsNwjsVersions = true }
                    }
                    Divider()
                    Button(L("移除组件…"), role: .destructive) { confirmsUninstall = true }
                        .disabled(store.isRuntimeInUse(entry.id))
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 26, height: 24)
                        .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(String(format: L("%@的更多操作"), "\(entry.definition.name)"))
                .help(store.isRuntimeInUse(entry.id) ? L("请先停止正在使用此引擎的游戏再移除组件") : L("重新安装或移除组件"))
            }
        } else {
            Button {
                store.installEngine(entry.id, force: false)
            } label: {
                Label(L("安装"), systemImage: "arrow.down.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(gameCount > 0 ? Color.tsumigeyaPrimaryLabel : Color.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        gameCount > 0 ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(gameCount > 0 ? Color.clear : Color.tsumigeyaBorder)
                    )
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 提示与下载进度

    private func warningView(_ warning: EngineStatus.Warning) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                switch warning {
                case .unverified:
                    Text(L("未在真实游戏上验证过启动"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(L("运行时的安装路径已实测；启动参数沿用通用约定，还没有真实游戏样本。"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                case .unverifiedLaunchOnly:
                    Text(L("启动参数未在真实游戏上验证"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(L("运行时（NW.js）已在 5 个真实游戏上验证过；TyranoScript 的启动方式还没样本。"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                case .upstreamGate(let reason):
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
    }

    private func progressView(_ progress: AppStore.EngineProgress) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            switch progress {
            case .step(let label):
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ProgressView()
                    .progressViewStyle(.linear)

            case .downloading(let name, let received, let total):
                if let total, total > 0 {
                    let fraction = min(1.0, Double(received) / Double(total))
                    HStack {
                        Text(name).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(fraction * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                } else {
                    Text(String(format: L("%@  已下载 %@"), "\(name)", "\(formatBytes(received))"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ProgressView()
                        .progressViewStyle(.linear)
                }
            }
        }
        .padding(10)
        .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
    }

    private func formatBytes(_ bytes: Int64) -> String { ByteFormat.human(bytes) }
}
