// 引擎页：管理 9 个引擎的运行时。页面要回答三件事（与 `EngineStatus` 一一对应）：哪些装了 / 哪些能装；
// 装了但装坏的（目录在、二进制缺）要能修；哪个不能跑或没验证过。
// 安装是异步长任务，UI 必须反映进度：RTP 有 244MB，没有进度用户会以为卡死然后强杀。
// 进度来自 `EngineInstaller.install(onProgress:)`，`.download` 可能没有 total（服务器不给 content-length），
// 那时不能显示 0%，要显示「已下 X MB」的不确定进度条。
import SwiftUI
import TsumigeyaCore

struct EnginesPage: View {
    @Environment(AppStore.self) private var store: AppStore
    var sidebarVisible: Bool = true
    var onToggleSidebar: (() -> Void)? = nil

    var body: some View {
        // 不依赖 `navigationTitle`：当前布局没有 `NavigationStack` / `SplitView` 容器，那个修饰符不生效。
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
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
                    Text(L("引擎管理")).font(.system(size: 24, weight: .bold))
                    Spacer()
                    Text(String(format: L("已就绪 %@ / %@"), "\(EngineStatus.installedCount(store.engineEntries))", "\(EngineRegistry.launchable.count)"))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Text(L("准备游戏所需的引擎组件即可，无需全部安装。Windows 程序可选择 Wine；重装与移除位于更多菜单中。"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(24)

            List {
                Section {
                    ForEach(store.engineEntries.filter { $0.definition.launchable }) { entry in
                        EngineRow(entry: entry)
                    }
                } header: {
                    Text(L("可用引擎组件"))
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.tsumigeyaCanvas)
        .task {
            store.refreshInstalledEngines()
            store.refreshEngineEntries()
        }
    }
}

// MARK: - 一行

struct EngineRow: View {
    let entry: EngineStatus.Entry
    @Environment(AppStore.self) private var store: AppStore
    @State private var confirmsUninstall = false
    @State private var showsNwjsVersions = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                // 状态点
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)

                Text(entry.definition.name)
                    .font(.system(size: 13, weight: .medium))

                let count = store.gameCount(usingEngine: entry.id)
                if count > 0 {
                    Text(String(format: L("库中 %@ 款"), "\(count)"))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.tsumigeyaLink)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.tsumigeyaLink.opacity(0.16), in: Capsule())
                }

                if !entry.definition.launchable {
                    Text(L("仅识别"))
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.15), in: Capsule())
                        .foregroundStyle(.secondary)
                }

                Spacer()

                actionArea
            }

            let capabilities = EngineCapabilities.forEngine(entry.id)
            VStack(alignment: .leading, spacing: 3) {
                Text(String(format: L("启动：%@"), "\(capabilities.launch)"))
                Text(String(format: L("翻译：%@"), "\(capabilities.translation)"))
                Text(String(format: L("作弊：%@"), "\(capabilities.cheats)"))
            }.font(.caption).foregroundStyle(.secondary)

            // 警告（两种语义分开显示，见 EngineStatus.Warning 的注释）
            if let warning = entry.warning {
                warningView(warning)
            }

            if let error = store.engineErrors[entry.id] {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }

            // 进度（安装中）
            if let progress = store.engineProgress[entry.id] {
                progressView(progress)
            }
        }
        .padding(.vertical, 12)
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

    // MARK: 状态色

    private var statusColor: Color {
        if !entry.definition.launchable { return .gray }
        // 复用运行时的引擎：颜色跟随它复用的那个（不独立表达「已装」）
        if EngineStatus.reusesRuntime(of: entry.definition) != nil {
            return entry.installed ? .green : Color.tsumigeyaCaution
        }
        return entry.installed ? .green : Color.tsumigeyaCaution
    }

    // MARK: 操作区

    @ViewBuilder
    private var actionArea: some View {
        // 只识别的引擎：没有运行时可装，只给一句说明。
        if !entry.definition.launchable {
            Text(L("需要 Windows 兼容层"))
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if let reused = EngineStatus.reusesRuntime(of: entry.definition) {
            // 复用别的运行时的引擎（Tyrano → NW.js）既不该显示已装（假阳性，用户会以为能重装），
            // 也不该显示安装（点了装的是 NW.js）。正确表达是告诉用户它用的是 NW.js，并把他引到那一项。
            HStack(spacing: 5) {
                Text(String(format: L("复用 %@"), "\(EngineRegistry.find(folder: reused)?.name ?? reused)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Image(systemName: entry.installed ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(entry.installed ? .green : Color.tsumigeyaCaution)
            }
        } else if store.engineProgress[entry.id] != nil {
            Button(L("取消")) {
                store.cancelEngineInstall(entry.id)
            }
            .controlSize(.small)
        } else if entry.installed {
            HStack(spacing: 6) {
                Text(L("已装"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Menu {
                    Button(L("重新安装")) { store.installEngine(entry.id, force: true) }
                    // NW.js 是唯一「多版本共存」的运行时：老游戏可能需要老版本。
                    // 只在已装时给这个入口，装第二个版本不会覆盖现有的。
                    if entry.id == "nwjs" {
                        Button(L("安装其它版本…")) { showsNwjsVersions = true }
                    }
                    Button(L("移除组件…"), role: .destructive) { confirmsUninstall = true }
                        .disabled(store.isRuntimeInUse(entry.id))
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(String(format: L("%@的更多操作"), "\(entry.definition.name)"))
                .help(store.isRuntimeInUse(entry.id) ? L("请先停止正在使用此引擎的游戏再移除组件") : L("重新安装或移除组件"))
            }
        } else {
            Button(L("安装")) {
                store.installEngine(entry.id, force: false)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }

    // MARK: 警告

    private func warningView(_ warning: EngineStatus.Warning) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                switch warning {
                case .unverified:
                    // 自我披露：路径从真下载包实测，但启动参数没在真实游戏上验过。说清楚，别让用户以为坏了。
                    Text(L("未在真实游戏上验证过启动"))
                        .font(.caption)
                    Text(L("运行时的安装路径已实测；启动参数沿用通用约定，还没有真实游戏样本。"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                case .unverifiedLaunchOnly:
                    // Tyrano：运行时（NW.js）是验过的，没验的是「怎么把 Tyrano 游戏拉起来」
                    Text(L("启动参数未在真实游戏上验证"))
                        .font(.caption)
                    Text(L("运行时（NW.js）已在 5 个真实游戏上验证过；TyranoScript 的启动方式还没样本。"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                case .upstreamGate(let reason):
                    Text(reason)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.leading, 15)
    }

    // MARK: 进度

    private func progressView(_ progress: AppStore.EngineProgress) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            switch progress {
            case .step(let label):
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                // 阶段切换时用不确定进度条（无法预知要多久）
                ProgressView()
                    .progressViewStyle(.linear)

            case .downloading(let name, let received, let total):
                if let total, total > 0 {
                    // ✅ 有总字节 → 确定进度
                    let fraction = min(1.0, Double(received) / Double(total))
                    ProgressView(value: fraction) {
                        Text("\(name)  \(Int(fraction * 100))%")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .progressViewStyle(.linear)
                } else {
                    // 没有总字节时不能用 0%：显示「已下 X MB」+ 不确定进度条，让用户知道它在动。
                    Text(String(format: L("%@  已下载 %@"), "\(name)", "\(formatBytes(received))"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    ProgressView()
                        .progressViewStyle(.linear)
                }
            }
        }
        .padding(.leading, 15)
    }

    /// 1024 进制，实现见 `ByteFormat.human`（与存档页共用同一份）。
    private func formatBytes(_ bytes: Int64) -> String { ByteFormat.human(bytes) }
}
