// 独立「游戏修改器」窗口：与「游戏翻译」彻底分离。
// MV/MZ 与 Tyrano 提供一键开启游戏内修改器 + 可视化功能卡片；RGSS 与 Ren'Py 提供外置实时数值搜索与变量锁定。
import SwiftUI
import AppKit
import TsumigeyaCore

struct TrainerToolWindow: View {
    static let windowID = "trainer-tool"

    @Environment(AppStore.self) private var store: AppStore
    let gameID: String

    @State private var session: AssistanceSession?
    @State private var isPinned = false
    @State private var isTranslucent = false
    @State private var isHoveringWindow = false

    private var game: GameRecord? {
        store.game(id: gameID) ?? store.games.first
    }

    private func resolvedSession(for game: GameRecord) -> AssistanceSession? {
        session ?? store.cachedAssistanceSession(for: game)
    }

    var body: some View {
        Group {
            if let game {
                VStack(spacing: 0) {
                    header(for: game)
                    Divider()
                    ScrollView {
                        content(for: game)
                            .padding(22)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollIndicators(.automatic)
                }
                .background(Color.tsumigeyaCanvas)
                .task(id: "\(store.dataDir)\0\(game.id)\0\(game.gamePath)") {
                    if game.gameEngine == "wine" || OfflineTarget.supports(game.gameEngine) {
                        session = nil
                    } else {
                        session = store.assistanceSession(for: game)
                    }
                }
            } else {
                ContentUnavailableView(
                    L("未找到对应游戏"),
                    systemImage: "slider.horizontal.3",
                    description: Text(L("请在主窗口中选择一款游戏后再打开游戏修改器。"))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.tsumigeyaCanvas)
            }
        }
        .frame(minWidth: 500, minHeight: 460)
        .tint(Color.tsumigeyaControlTint)
        .onHover { isHoveringWindow = $0 }
        .background(
            TrainerWindowBridge(
                isPinned: isPinned,
                alpha: isTranslucent ? (isHoveringWindow ? 0.95 : 0.72) : 1.0
            )
        )
    }

    private func header(for game: GameRecord) -> some View {
        let title = store.displayTitle(for: game)
        let work = store.meta(for: game.id)?.work
        let engineName = EngineRegistry.find(folder: game.gameEngine)?.name ?? game.gameEngine
        let activeSession = resolvedSession(for: game)

        return HStack(spacing: 12) {
            GameArtwork(
                source: ArtworkSource(
                    url: store.artworkURL(for: game, preferPreview: false),
                    external: work?.isExternal == true,
                    title: title
                ),
                contentMode: .fill,
                isBlurred: store.isCoverBlurEnabled
            )
            .frame(width: 48, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(activeSession?.project?.displayName ?? engineName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if store.runningGames[game.id] != nil {
                        HStack(spacing: 4) {
                            Circle().fill(Color.green).frame(width: 6, height: 6)
                            Text(L("运行中")).font(.caption2).foregroundStyle(.green)
                        }
                    }
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                Button {
                    isPinned.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 11))
                        Text(L("置顶"))
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(isPinned ? Color.tsumigeyaPrimaryLabel : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(isPinned ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(isPinned ? Color.clear : Color.tsumigeyaBorder))
                }
                .buttonStyle(.plain)
                .help(L("置顶悬浮在游戏窗口上方"))

                Button {
                    isTranslucent.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isTranslucent ? "circle.lefthalf.filled" : "circle.dashed")
                            .font(.system(size: 11))
                        Text(L("半透明"))
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(isTranslucent ? Color.tsumigeyaPrimaryLabel : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(isTranslucent ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(isTranslucent ? Color.clear : Color.tsumigeyaBorder))
                }
                .buttonStyle(.plain)
                .help(L("半透明显示，鼠标移入自动清晰"))
            }

            if game.gameEngine == "wine" {
                let memSession = store.wineMemorySession(for: game)
                if memSession.isAttached {
                    HStack(spacing: 5) {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                        Text(L("已连接"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.green)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.12), in: Capsule())
                } else {
                    Text(L("未连接"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.tsumigeyaSurface, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
                }
            } else if let activeSession, activeSession.project?.module.cheats != nil {
                if activeSession.isCheatsActive {
                    HStack(spacing: 5) {
                        Circle().fill(Color.green).frame(width: 6, height: 6)
                        Text(L("修改器已开启"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.green)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.12), in: Capsule())
                } else {
                    Text(L("未开启"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.tsumigeyaSurface, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color.tsumigeyaTopBar)
    }

    @ViewBuilder
    private func content(for game: GameRecord) -> some View {
        let engine = WineRuntime.canonicalEngine(game.gameEngine)
        if engine == "wine" {
            WineMemoryTrainerView(session: store.wineMemorySession(for: game))
        } else if engine == "easyrpg" {
            EasyRPGSaveTrainerView(game: game)
        } else if engine == "nscripter" {
            NScripterSaveTrainerView(game: game)
        } else if let activeSession = resolvedSession(for: game) {
            if let project = activeSession.project, project.module.cheats != nil {
                TrainerWorkflowContent(session: activeSession, project: project)
            } else {
                ContentUnavailableView(
                    L("此引擎暂不支持内置修改器"),
                    systemImage: "slider.horizontal.3",
                    description: Text(activeSession.error ?? L("当前引擎尚未接入内置修改器；可正常通过启动器游玩。"))
                )
                .padding(.vertical, 40)
            }
        } else {
            ProgressView(L("正在识别游戏引擎…"))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 60)
        }
    }
}

// MARK: - 一键修改器主界面

private struct TrainerWorkflowContent: View {
    @Bindable var session: AssistanceSession
    let project: AssistanceProject
    @Environment(AppStore.self) private var store: AppStore

    private var running: Bool { store.runningGames[session.game.id] != nil }
    private var active: Bool { session.isCheatsActive }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let error = session.error {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(error)
                        .font(.callout)
                        .textSelection(.enabled)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.red.opacity(0.25)))
            }

            heroToggleCard

            if project.usesFileBridge {
                if active {
                    LiveAssistanceView(session: session)
                } else {
                    bridgePreviewCard
                }
            } else {
                inGameCapabilitiesGrid
            }

            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(L("修改数值可能写入存档并影响剧情分支，建议先在游戏详情「存档」页导出备份。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
        }
    }

    private var heroToggleCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(active ? Color.green.opacity(0.14) : Color.tsumigeyaSurface)
                        .frame(width: 40, height: 40)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(active ? Color.green.opacity(0.35) : Color.tsumigeyaBorder)
                        )
                    Image(systemName: active ? "bolt.fill" : "slider.horizontal.3")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(active ? .green : .secondary)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(project.usesFileBridge ? L("实时数值修改器") : L("游戏内悬浮修改器"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(statusSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)
            }

            if active && !project.usesFileBridge {
                HStack(spacing: 8) {
                    Text(L("呼出方式"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("⇧F8")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
                    Text(L("或点击游戏窗口右上角「游戏辅助」按钮"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.tsumigeyaSurface.opacity(0.7), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if running {
                Label(L("游戏正在运行，退出游戏后才能开启或关闭修改器。"), systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                if !active {
                    Button {
                        session.setCheatsEnabled(true)
                    } label: {
                        Label(L("一键开启修改器"), systemImage: "bolt.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.tsumigeyaPrimaryLabel)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 8)
                            .background(Color.tsumigeyaPrimaryFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(running || session.busy)
                } else {
                    Button(L("关闭修改器")) {
                        session.setCheatsEnabled(false)
                    }
                    .buttonStyle(.bordered)
                    .disabled(running || session.busy)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private var statusSubtitle: String {
        if active {
            if project.usesFileBridge {
                return L("已开启。启动游戏并进入存档后，下方会自动连接并实时读写游戏数值。")
            }
            return L("已开启。下次启动游戏即可直接在画面内使用，无需保持启动器开启。")
        }
        if project.usesFileBridge {
            return L("一键开启后，可在游玩时通过本窗口搜索、修改并锁定游戏内数值与开关。")
        }
        return L("一键开启后，启动游戏即可按 ⇧F8 呼出内置修改面板；原始游戏文件会自动备份。")
    }

    // MARK: - 游戏内悬浮面板功能卡片（MV/MZ & Tyrano）

    private struct CapabilityItem: Identifiable {
        let id = UUID()
        let icon: String
        let title: String
        let detail: String
    }

    private var capabilityItems: [CapabilityItem] {
        if project.engine == .rpgMaker {
            return [
                CapabilityItem(icon: "bag.fill", title: L("物品与装备"), detail: L("自动分栏浏览道具、武器与防具，支持 ±1／±100、批量设置与锁定")),
                CapabilityItem(icon: "slider.horizontal.3", title: L("变量与开关"), detail: L("按名称或编号快速搜索、编辑并持续锁定剧情开关与变量")),
                CapabilityItem(icon: "heart.fill", title: L("角色与队伍"), detail: L("修改角色能力值、切换装备槽，支持一键全队满血满蓝")),
                CapabilityItem(icon: "magnifyingglass", title: L("数值搜索器"), detail: L("已知／未知数值扫描，按增加、减少、变化逐次筛出目标项")),
                CapabilityItem(icon: "hare.fill", title: L("探索加速"), detail: L("自由调节游戏与移动倍速、关闭随机遇敌、开启穿墙移动")),
                CapabilityItem(icon: "map.fill", title: L("地图与事件"), detail: L("搜索地图并坐标传送，查看及直接触发地图事件与公共事件")),
            ]
        }
        if project.engine == .webGeneric {
            return [
                CapabilityItem(icon: "hare.fill", title: L("游戏变速"), detail: L("支持 0.5x–5x 页面时钟缩放，一键恢复原速")),
                CapabilityItem(icon: "magnifyingglass", title: L("全局数值查找"), detail: L("扫描全局对象中的数值，按增减与变化逐次筛选并锁定")),
                CapabilityItem(icon: "curlybraces", title: L("对象浏览"), detail: L("按属性路径查看并直接修改全局标量字段")),
                CapabilityItem(icon: "externaldrive.fill", title: L("本地存储编辑"), detail: L("查看与编辑 localStorage 中的存档键值")),
            ]
        }
        return [
            CapabilityItem(icon: "slider.horizontal.3", title: L("游戏与系统变量"), detail: L("实时查看、修改与锁定 Tyrano 游戏变量和系统变量")),
            CapabilityItem(icon: "magnifyingglass", title: L("数值筛选"), detail: L("支持按增加、减少与变化快速筛选定位目标变量")),
        ]
    }

    private var inGameCapabilitiesGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("游戏内可用功能"))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                spacing: 12
            ) {
                ForEach(capabilityItems) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 7) {
                            Image(systemName: item.icon)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text(item.title)
                                .font(.system(size: 13, weight: .semibold))
                        }
                        Text(item.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(13)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
                }
            }
        }
    }

    private var bridgePreviewCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("开启后可使用以下能力"))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(project.module.cheatInstructions)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }
}

private struct TrainerWindowBridge: NSViewRepresentable {
    let isPinned: Bool
    let alpha: CGFloat

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { apply(to: view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { apply(to: nsView.window) }
    }

    private func apply(to window: NSWindow?) {
        guard let window else { return }
        let targetLevel: NSWindow.Level = isPinned ? .floating : .normal
        if window.level != targetLevel {
            window.level = targetLevel
        }
        if isPinned {
            window.collectionBehavior.insert(.fullScreenAuxiliary)
        } else {
            window.collectionBehavior.remove(.fullScreenAuxiliary)
        }
        if abs(window.alphaValue - alpha) > 0.01 {
            window.animator().alphaValue = alpha
        }
    }
}
