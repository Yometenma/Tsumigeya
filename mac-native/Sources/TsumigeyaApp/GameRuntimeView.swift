// 作品详情「启动配置」子页：将运行环境状态、常用画面/版本设置与底层高级参数分层呈现，
// 让普通玩家开箱即懂，同时保留完整引擎参数编辑能力。
import SwiftUI
import AppKit
import TsumigeyaCore

struct GameRuntimeView: View {
    let game: GameRecord
    var onShowDiagnostics: () -> Void
    var onShowRelocation: () -> Void
    var onManageEngines: (() -> Void)? = nil

    @Environment(AppStore.self) private var store: AppStore

    @State private var inlineArgs: [String: JSONValue]
    @State private var inlineArgsLoadedFor: String?
    @State private var inlineArgsError: String?
    @State private var inlineArgsSaved = false
    @State private var inlineSavedTask: Task<Void, Never>?
    @State private var showAdvanced = false
    @State private var pendingEngineSwitch: String?
    @State private var showResetWinePrefixConfirm = false

    init(
        game: GameRecord,
        onShowDiagnostics: @escaping () -> Void,
        onShowRelocation: @escaping () -> Void,
        onManageEngines: (() -> Void)? = nil
    ) {
        self.game = game
        self.onShowDiagnostics = onShowDiagnostics
        self.onShowRelocation = onShowRelocation
        self.onManageEngines = onManageEngines
        _inlineArgs = State(initialValue: game.gameArgs ?? [:])
        _inlineArgsLoadedFor = State(initialValue: game.id)
    }

    private var isRunning: Bool { store.runningGames[game.id] != nil }
    private var isWineBusy: Bool { store.isWineContainerBusy(gameID: game.id) }
    private var isInitializingWine: Bool {
        isRunning && game.gameEngine == "wine" && store.wineLaunchPhases[game.id] == .initializing
    }
    private var runtimeFolder: String { store.effectiveRuntimeFolder(for: game.gameEngine) }
    private var isLaunchable: Bool { EngineRegistry.find(folder: game.gameEngine)?.launchable == true }
    private var wineBackendKind: WineBackendKind { store.effectiveWineBackendKind(for: game) }
    private var needsRuntimeInstall: Bool {
        guard isLaunchable else { return false }
        if game.gameEngine == "wine" {
            return !store.isWineBackendReady(for: game)
        }
        return !store.isEngineInstalled(game.gameEngine)
    }
    private var canInstallMissingRuntime: Bool {
        needsRuntimeInstall && (game.gameEngine != "wine" || wineBackendKind == .managed)
    }
    private var isInstalling: Bool { store.engineProgress[runtimeFolder] != nil }

    private var engineDisplayName: String {
        EngineRegistry.find(folder: game.gameEngine)?.name ?? game.gameEngine
    }

    private var runtimeDisplayName: String {
        EngineRegistry.find(folder: runtimeFolder)?.name ?? runtimeFolder
    }

    private var inlineArgsDirty: Bool {
        inlineArgs != (game.gameArgs ?? [:])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            runtimeHeroCard

            if inlineArgsDirty || inlineArgsSaved || inlineArgsError != nil {
                saveFeedbackBar
            }

            engineParametersSection

            if game.gameEngine == "wine" {
                wineEnvironmentCard
            }

            gameLocationCard
        }
        .task(id: "\(game.id):\(game.gameEngine)") {
            syncInlineArgsIfNeeded(force: false)
            if game.gameEngine == "wine" {
                store.refreshWineContainerInfo(for: game)
            }
        }
        .onChange(of: game.gameArgs) { _, _ in
            syncInlineArgsIfNeeded(force: true)
            if game.gameEngine == "wine" {
                store.refreshWineContainerInfo(for: game)
            }
        }
        .onChange(of: game.gameEngine) { _, _ in
            syncInlineArgsIfNeeded(force: true)
            showAdvanced = false
        }
        .onDisappear {
            inlineSavedTask?.cancel()
            inlineSavedTask = nil
        }
        .alert(
            L("切换运行引擎？"),
            isPresented: Binding(
                get: { pendingEngineSwitch != nil },
                set: { if !$0 { pendingEngineSwitch = nil } }
            )
        ) {
            Button(L("确认切换"), role: .destructive) {
                if let target = pendingEngineSwitch {
                    pendingEngineSwitch = nil
                    switchEngine(to: target)
                }
            }
            Button(L("取消"), role: .cancel) {
                pendingEngineSwitch = nil
            }
        } message: {
            Text(engineSwitchConfirmMessage)
        }
        .alert(L("重置 Windows 容器？"), isPresented: $showResetWinePrefixConfirm) {
            Button(L("确认重置"), role: .destructive) {
                store.resetWinePrefix(for: game)
            }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("将清空这款游戏的独立 Windows 容器（包括 C 盘文件、注册表与已补齐的运行库）。\n\n如果游戏将存档保存在容器的 AppData 或 Documents 目录中，重置后这些存档会一并丢失且无法恢复。请先确认已完成备份。"))
        }
    }

    // MARK: - 顶部运行环境状态 Hero 卡片

    private var runtimeHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(heroBadgeBackground)
                        .frame(width: 40, height: 40)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(heroBadgeBorder)
                        )
                    Image(systemName: heroBadgeIcon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(heroBadgeForeground)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(engineDisplayName)
                        .font(.system(size: 15, weight: .semibold))
                    Text(heroSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                heroStatusPill
            }

            HStack(spacing: 10) {
                if canInstallMissingRuntime && !isInstalling && !isRunning {
                    Button {
                        store.installEngine(runtimeFolder, force: false)
                    } label: {
                        Label(
                            String(format: L("安装 %@"), runtimeDisplayName),
                            systemImage: "arrow.down.circle.fill"
                        )
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.tsumigeyaPrimaryLabel)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.tsumigeyaPrimaryFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    onShowDiagnostics()
                } label: {
                    Label(L("启动自检…"), systemImage: "stethoscope")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.bordered)

                if let onManageEngines {
                    Button {
                        onManageEngines()
                    } label: {
                        Label(L("管理引擎"), systemImage: "wrench.and.screwdriver")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                }

                Menu {
                    ForEach(EngineRegistry.all, id: \.folder) { engine in
                        Button {
                            requestSwitchEngine(to: engine.folder)
                        } label: {
                            if engine.folder == game.gameEngine {
                                Label(engineMenuLabel(engine), systemImage: "checkmark")
                            } else {
                                Text(engineMenuLabel(engine))
                            }
                        }
                    }
                } label: {
                    Label(L("切换引擎"), systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .menuStyle(.borderedButton)
                .fixedSize()
                .disabled(isRunning)
                .help(isRunning
                      ? L("游戏运行中不可切换引擎，请先停止游戏。")
                      : L("仅在自动识别有误时更换运行引擎；切换后会重置当前引擎的启动参数。"))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private var heroBadgeIcon: String {
        if isRunning { return "play.fill" }
        if !isLaunchable { return "info.circle" }
        if needsRuntimeInstall { return "arrow.down.circle" }
        return "checkmark.circle.fill"
    }

    private var heroBadgeForeground: Color {
        if isRunning || (isLaunchable && !needsRuntimeInstall) { return .green }
        if needsRuntimeInstall { return .orange }
        return .secondary
    }

    private var heroBadgeBackground: Color {
        if isRunning || (isLaunchable && !needsRuntimeInstall) { return Color.green.opacity(0.14) }
        if needsRuntimeInstall { return Color.orange.opacity(0.14) }
        return Color.tsumigeyaSurface
    }

    private var heroBadgeBorder: Color {
        if isRunning || (isLaunchable && !needsRuntimeInstall) { return Color.green.opacity(0.35) }
        if needsRuntimeInstall { return Color.orange.opacity(0.35) }
        return Color.tsumigeyaBorder
    }

    private var heroSubtitle: String {
        if isInitializingWine {
            return L("正在首次初始化 Windows 环境，通常需要 10–30 秒，请稍候…")
        }
        if isRunning {
            return L("游戏正在运行中，下方修改的参数会在下次启动游戏时生效。")
        }
        if !isLaunchable {
            return L("当前版本仅支持识别此引擎，暂未接入直接启动。")
        }
        if isInstalling {
            return String(format: L("正在安装 %@ 运行组件，完成后即可直接启动游玩。"), runtimeDisplayName)
        }
        if needsRuntimeInstall {
            if game.gameEngine == "wine" && wineBackendKind == .crossover {
                return L("未在本机检测到 CrossOver，请确认已安装 CrossOver.app 或切回内置 Wine 后端。")
            }
            if game.gameEngine == "wine" && wineBackendKind == .custom {
                return L("自定义外部 Wine 路径无效或未配置，请前往「设置 → 通用 → 启动与引擎」检查路径。")
            }
            return String(format: L("缺少 %@ 运行组件，点击下方按钮一键安装后即可游玩。"), runtimeDisplayName)
        }
        return L("运行环境已就绪。")
    }

    @ViewBuilder
    private var heroStatusPill: some View {
        if isInitializingWine {
            statusPill(text: L("正在初始化环境"), dot: .orange, tint: .orange, bg: Color.orange.opacity(0.12))
        } else if isRunning {
            statusPill(text: L("正在游玩"), dot: .green, tint: .green, bg: Color.green.opacity(0.12))
        } else if !isLaunchable {
            statusPill(text: L("仅识别"), dot: nil, tint: .secondary, bg: Color.tsumigeyaSurface, bordered: true)
        } else if isInstalling {
            statusPill(text: L("正在安装"), dot: .orange, tint: .orange, bg: Color.orange.opacity(0.12))
        } else if needsRuntimeInstall {
            statusPill(text: L("需安装组件"), dot: .orange, tint: .orange, bg: Color.orange.opacity(0.12))
        } else {
            statusPill(text: L("已就绪"), dot: .green, tint: .green, bg: Color.green.opacity(0.12))
        }
    }

    private func statusPill(
        text: String, dot: Color?, tint: Color, bg: Color, bordered: Bool = false
    ) -> some View {
        StatusPill(text: text, dot: dot, tint: tint, bg: bg, bordered: bordered)
    }

    // MARK: - 统一未保存变更 / 保存反馈条

    private var saveFeedbackBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let inlineArgsError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(inlineArgsError)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.red.opacity(0.25)))
            }

            if inlineArgsDirty {
                HStack(spacing: 10) {
                    Circle().fill(Color.orange).frame(width: 7, height: 7)
                    Text(L("有未保存的设置更改"))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    Button(L("还原")) {
                        inlineArgs = game.gameArgs ?? [:]
                        inlineArgsError = nil
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        saveInlineArgs()
                    } label: {
                        Text(L("保存设置"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.tsumigeyaPrimaryLabel)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Color.tsumigeyaPrimaryFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.orange.opacity(0.28)))
            } else if inlineArgsSaved {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(L("设置已保存，下次启动游戏时生效。"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.green.opacity(0.25)))
            }
        }
    }

    // MARK: - 引擎参数（常用 + 高级分层）

    @ViewBuilder
    private var engineParametersSection: some View {
        let manifest = store.manifest(for: game.gameEngine)
        if let manifest {
            if manifest.gameArgs.isEmpty {
                readyOutOfTheBoxCard
            } else {
                let ordered = manifest.orderedGameArgs
                let basic = ordered
                    .filter { !EngineArgsLabels.isAdvanced(engine: game.gameEngine, key: $0.name) }
                    .sorted {
                        EngineArgsLabels.basicSortOrder(engine: game.gameEngine, key: $0.name)
                            < EngineArgsLabels.basicSortOrder(engine: game.gameEngine, key: $1.name)
                    }
                let advanced = ordered.filter { EngineArgsLabels.isAdvanced(engine: game.gameEngine, key: $0.name) }

                if !basic.isEmpty {
                    basicParametersCard(items: basic)
                } else {
                    readyOutOfTheBoxCard
                }

                if !advanced.isEmpty {
                    advancedParametersCard(items: advanced)
                }
            }
        } else {
            readOnlyEngineArgsCard
        }
    }

    private var readyOutOfTheBoxCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 32)
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
            VStack(alignment: .leading, spacing: 2) {
                Text(L("开箱即用"))
                    .font(.system(size: 13.5, weight: .semibold))
                Text(L("此引擎无需手动调参，直接点击「开始游戏」即可游玩。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private func basicParametersCard(items: [(name: String, def: GameArgDef)]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("常用设置"))
                .font(.system(size: 14, weight: .semibold))

            if !showAdvanced && MkxpzPerformanceHintView.hasWarning(engine: game.gameEngine, gameArgs: inlineArgs) {
                MkxpzPerformanceHintView(engine: game.gameEngine, gameArgs: inlineArgs)
            }

            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.name) { idx, pair in
                    if idx > 0 {
                        Divider().padding(.vertical, 10)
                    }
                    argRow(for: pair)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private func advancedParametersCard(items: [(name: String, def: GameArgDef)]) -> some View {
        let customizedCount = countCustomized(items: items)
        let hasPerfWarning = MkxpzPerformanceHintView.hasWarning(engine: game.gameEngine, gameArgs: inlineArgs)

        return DisclosureGroup(
            isExpanded: $showAdvanced,
            content: {
                VStack(alignment: .leading, spacing: 12) {
                    MkxpzPerformanceHintView(engine: game.gameEngine, gameArgs: inlineArgs)

                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.name) { idx, pair in
                            if idx > 0 {
                                Divider().padding(.vertical, 10)
                            }
                            argRow(for: pair)
                        }
                    }
                }
                .padding(.top, 12)
            },
            label: {
                HStack(spacing: 8) {
                    Text(L("高级与兼容选项"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(L("一般无需修改"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if customizedCount > 0 {
                        Text(String(format: L("已调整 %lld 项"), Int64(customizedCount)))
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.tsumigeyaSurface, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
                    }
                    if hasPerfWarning && !showAdvanced {
                        Circle().fill(Color.orange).frame(width: 6.5, height: 6.5)
                    }
                }
            }
        )
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private func argRow(for pair: (name: String, def: GameArgDef)) -> some View {
        let isMouseMapDisabled = game.gameEngine == "mkxpz"
            && pair.name == "mouseMapMove"
            && inlineArgs["mouseControl"]?.boolValue != true
        return EngineArgRow(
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
            availableVersions: store.availableVersions(for: pair.def, engine: game.gameEngine),
            isDisabled: (pair.name == "executable" && game.gameEngine == "wine" && isRunning) || isMouseMapDisabled,
            onBrowseExecutable: (pair.name == "executable" && game.gameEngine == "wine") ? { pickWineExecutable() } : nil
        )
    }

    @ViewBuilder
    private var readOnlyEngineArgsCard: some View {
        let args = game.gameArgs ?? [:]
        if !args.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("已保存的启动设置"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(L("安装运行引擎后即可在线调整这些选项。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 0) {
                    ForEach(Array(args.keys.sorted().enumerated()), id: \.element) { idx, key in
                        if idx > 0 { Divider().padding(.leading, 12) }
                        HStack(alignment: .center, spacing: 12) {
                            Text(EngineArgsLabels.label(
                                engine: game.gameEngine, key: key, manifestLabel: nil
                            ))
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                            Spacer()
                            Text(describe(args[key]!))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                    }
                }
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
        }
    }

    // MARK: - Wine 独立 Windows 容器卡片

    private var wineEnvironmentCard: some View {
        let isResetting = store.wineResettingGames.contains(game.id)
        let isSizeLoading = store.winePrefixSizeLoading.contains(game.id)
        let prefixBytes = store.winePrefixSizes[game.id]
        let installedRuntimes = store.wineInstalledRuntimes[game.id] ?? []
        let activeProgress = store.wineRuntimeProgress[game.id]
        let runtimeError = store.wineRuntimeErrors[game.id]
        let showD3D12Hint = store.wineD3D12HintGames.contains(game.id)
        let activeBackendName = store.wineBackendDisplayName(for: game)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "macwindow")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(L("Windows 兼容容器"))
                            .font(.system(size: 14, weight: .semibold))
                        Text(activeBackendName)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.tsumigeyaSurface, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
                        winePrefixSizeBadge(isResetting: isResetting, isLoading: isSizeLoading, bytes: prefixBytes)
                    }
                    Text(wineBackendKind == .managed
                         ? L("为这款游戏提供独立的 C 盘、注册表与运行库环境，可在此安装补丁或排查兼容问题。")
                         : L("当前使用外部后端的独立隔离容器，与内置 Wine 容器互不干扰，避免跨版本混写损坏环境。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                Button {
                    store.openWineDriveC(for: game)
                } label: {
                    Label(L("打开 C 盘"), systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(L("查看日志")) {
                    store.revealWineLastLaunchLog(for: game)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if showD3D12Hint {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("检测到 Direct3D 12 重度 3D 特征"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(L("本机已安装 CrossOver。若内置 Wine 运行掉帧或画面异常，可尝试为这款游戏切换到 CrossOver 后端（使用独立容器）。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button(L("切换至 CrossOver")) {
                        inlineArgs["wineBackend"] = .string(WineBackendSelection.crossover.rawValue)
                        saveInlineArgs()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isWineBusy)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.orange.opacity(0.24)))
            }

            HStack(spacing: 8) {
                Button {
                    pickAndRunWineAuxiliaryExecutable()
                } label: {
                    Label(L("在容器内运行 EXE…"), systemImage: "terminal")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isWineBusy || needsRuntimeInstall)
                .help(L("在当前游戏容器内运行补丁、汉化包或 DLC 安装程序（.exe / .msi）。"))

                Button {
                    store.repairWineFonts(for: game)
                } label: {
                    Label(L("重修中日文字体"), systemImage: "character.book.closed")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isWineBusy)

                Button(role: .destructive) {
                    showResetWinePrefixConfirm = true
                } label: {
                    Label(isResetting ? L("正在重置…") : L("重置容器…"), systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isWineBusy)

                Spacer(minLength: 4)

                Button(L("高级：打开 winecfg")) {
                    store.configureWine(game: game)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isWineBusy || needsRuntimeInstall)
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("常见运行库补齐"))
                        .font(.system(size: 13, weight: .semibold))
                    Text(L("遇到缺少 vcruntime140、d3dx9 等系统组件报错时，可在此一键补齐到当前容器。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let runtimeError {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(runtimeError)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                        Spacer(minLength: 4)
                        Button {
                            store.wineRuntimeErrors.removeValue(forKey: game.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.red.opacity(0.24)))
                }

                VStack(spacing: 0) {
                    ForEach(Array(WineRuntimePackages.catalog.enumerated()), id: \.element.id) { idx, pkg in
                        if idx > 0 {
                            Divider().padding(.vertical, 8)
                        }
                        wineRuntimePackageRow(
                            package: pkg,
                            isInstalled: installedRuntimes.contains(pkg.id),
                            progress: activeProgress?.packageID == pkg.id ? activeProgress : nil
                        )
                    }
                }
                .padding(12)
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

                if store.wineUnityGames.contains(game.id) || store.xunityDeployedGames.contains(game.id) {
                    let isDeployed = store.xunityDeployedGames.contains(game.id)
                    let isDeploying = store.xunityDeployingGames.contains(game.id)
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(L("Unity 原位实时汉化（BepInEx + XUnity）"))
                                    .font(.system(size: 12.5, weight: .medium))
                                if isDeployed {
                                    statusPill(text: L("已部署"), dot: .green, tint: .green, bg: Color.green.opacity(0.12))
                                }
                                if store.xunityBridgePort > 0 {
                                    statusPill(
                                        text: String(format: L("桥接 :%lld"), Int64(store.xunityBridgePort)),
                                        dot: .blue, tint: .blue, bg: Color.blue.opacity(0.12)
                                    )
                                }
                            }
                            Text(L("一键部署 BepInEx 与 XUnity.AutoTranslator 并转发至 Tsumigeya 当前翻译服务，无需 OCR 即可原位显示译文。"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Button(store.xunityBridgePort > 0 ? L("停止桥接") : L("启动桥接")) {
                            store.toggleXUnityBridge()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button(isDeploying ? L("部署中…") : (isDeployed ? L("更新配置") : L("一键部署"))) {
                            store.deployXUnity(for: game)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(isDeploying || isWineBusy)
                    }
                    .padding(12)
                    .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
                }
            }

            Text(L("Wine 为这款游戏保留了独立的 Windows 环境，请仅运行来源可信的程序。"))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    @ViewBuilder
    private func winePrefixSizeBadge(isResetting: Bool, isLoading: Bool, bytes: Int64?) -> some View {
        if isResetting {
            Text(L("正在重置…"))
                .font(.caption2.weight(.medium))
                .foregroundStyle(.orange)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.orange.opacity(0.12), in: Capsule())
        } else if isLoading && bytes == nil {
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text(L("正在统计占用…"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } else if let bytes {
            Text(bytes == 0 ? L("尚未初始化") : String(format: L("容器占用 %@"), ByteFormat.human(bytes)))
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color.tsumigeyaSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
        }
    }

    private func wineRuntimePackageRow(
        package pkg: WineRuntimePackage,
        isInstalled: Bool,
        progress: WineRuntimeInstallProgress?
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(pkg.displayName)
                            .font(.system(size: 12.5, weight: .medium))
                        if isInstalled && progress == nil {
                            statusPill(text: L("已补齐"), dot: .green, tint: .green, bg: Color.green.opacity(0.12))
                        }
                    }
                    Text(pkg.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                if progress != nil {
                    Button(L("取消")) {
                        store.cancelWineRuntimeInstall(gameID: game.id)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Button(isInstalled ? L("重新安装") : L("一键补齐")) {
                        store.installWineRuntimePackage(pkg.id, for: game)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isWineBusy || needsRuntimeInstall)
                }
            }

            if let progress {
                VStack(alignment: .leading, spacing: 4) {
                    switch progress.stage {
                    case .downloading(let received, let total):
                        if let total, total > 0 {
                            ProgressView(value: Double(received), total: Double(total))
                                .progressViewStyle(.linear)
                        } else {
                            ProgressView()
                                .progressViewStyle(.linear)
                        }
                    default:
                        ProgressView()
                            .progressViewStyle(.linear)
                    }
                    Text(wineRuntimeProgressText(progress))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func wineRuntimeProgressText(_ progress: WineRuntimeInstallProgress) -> String {
        let stepPrefix = progress.stepCount > 1
            ? "[\(min(progress.stepIndex + 1, progress.stepCount))/\(progress.stepCount)] "
            : ""
        switch progress.stage {
        case .downloading(let received, let total):
            if let total, total > 0 {
                return stepPrefix + String(
                    format: L("正在下载 %@（%@ / %@）…"),
                    progress.assetName,
                    ByteFormat.human(received),
                    ByteFormat.human(total)
                )
            }
            return stepPrefix + String(
                format: L("正在下载 %@（%@）…"),
                progress.assetName,
                ByteFormat.human(received)
            )
        case .verifying:
            return stepPrefix + String(format: L("正在校验 %@ (SHA-256)…"), progress.assetName)
        case .extracting:
            return stepPrefix + String(format: L("正在解压 %@…"), progress.assetName)
        case .installing:
            return stepPrefix + String(format: L("正在容器中静音安装 %@，请稍候…"), progress.assetName)
        case .completed:
            return L("已完成补齐。")
        }
    }

    // MARK: - 游戏文件位置卡片

    private var gameLocationCard: some View {
        let folderPath = DetectPath.gameDirForFiles(game.gamePath)
        let folderName = (folderPath as NSString).lastPathComponent
        let displayPath = (game.gamePath as NSString).abbreviatingWithTildeInPath

        return HStack(alignment: .center, spacing: 12) {
            Image(systemName: "folder")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 32)
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

            VStack(alignment: .leading, spacing: 2) {
                Text(folderName.isEmpty ? L("游戏目录") : folderName)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(displayPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(game.gamePath)
            }

            Spacer(minLength: 8)

            Button {
                store.revealInFinder(game: game)
            } label: {
                Label(L("访达"), systemImage: "folder")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button(L("重新定位…")) {
                onShowRelocation()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isRunning)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    // MARK: - 辅助逻辑

    private func countCustomized(items: [(name: String, def: GameArgDef)]) -> Int {
        items.reduce(into: 0) { count, pair in
            guard let explicit = inlineArgs[pair.name] else { return }
            if let defVal = pair.def.defaultValue {
                if !valuesEquivalent(explicit, defVal) { count += 1 }
            } else {
                count += 1
            }
        }
    }

    private func valuesEquivalent(_ a: JSONValue, _ b: JSONValue) -> Bool {
        if a == b { return true }
        if let sa = EngineArgsOptions.normalizedValue(a),
           let sb = EngineArgsOptions.normalizedValue(b) {
            return sa == sb
        }
        return false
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
        flashSaved()
    }

    private func engineMenuLabel(_ engine: EngineDefinition) -> String {
        engine.launchable ? engine.name : String(format: L("%@（仅识别）"), "\(engine.name)")
    }

    private var engineSwitchConfirmMessage: String {
        guard let target = pendingEngineSwitch else { return "" }
        let targetName = EngineRegistry.find(folder: target)?.name ?? target
        let hasArgs = !(game.gameArgs ?? [:]).isEmpty || !inlineArgs.isEmpty
        if hasArgs {
            return String(
                format: L("将运行引擎切换为「%@」？切换后会重置当前引擎的启动参数，可在切换后重新调整。"),
                targetName
            )
        }
        return String(
            format: L("将运行引擎切换为「%@」？仅建议在自动识别有误时手动更改。"),
            targetName
        )
    }

    private func requestSwitchEngine(to folder: String) {
        guard !isRunning, folder != game.gameEngine else { return }
        pendingEngineSwitch = folder
    }

    private func switchEngine(to folder: String) {
        inlineArgsError = nil
        guard store.updateGame(id: game.id, title: game.gameTitle, engine: folder, gameArgs: [:]) else {
            inlineArgsError = store.lastAddGameError ?? L("保存失败")
            return
        }
        inlineArgs = [:]
        showAdvanced = false
        let name = EngineRegistry.find(folder: folder)?.name ?? folder
        store.showToast(String(format: L("已切换运行引擎为 %@"), name))
    }

    private func flashSaved() {
        inlineSavedTask?.cancel()
        withAnimation(.easeInOut(duration: 0.15)) { inlineArgsSaved = true }
        inlineSavedTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(2000))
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

    private func pickAndRunWineAuxiliaryExecutable() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.message = L("选择要在当前游戏容器内运行的补丁、汉化包或安装程序（.exe / .msi）")
        panel.directoryURL = URL(fileURLWithPath: DetectPath.gameDirForFiles(game.gamePath))
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            store.runExecutableInWinePrefix(game: game, executablePath: url.path)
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
}
