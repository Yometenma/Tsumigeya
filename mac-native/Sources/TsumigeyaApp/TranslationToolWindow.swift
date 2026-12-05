// 独立「游戏翻译」窗口：按 1. 准备文本 → 2. 翻译与校对 → 3. 应用到游戏 的自然顺序引导，
// 与「游戏修改器」彻底分离；支持 MTool JSON 拖拽导入、术语表、多路并发与游戏内热切换。
import SwiftUI
import AppKit
import UniformTypeIdentifiers
#if canImport(Translation)
import Translation

// Swift 6 严格并发下 TranslationSession 非 Sendable；仅在单条串行循环中调用，无并发竞争。
private struct AppleTranslationSessionBox: @unchecked Sendable {
    let session: TranslationSession
}
#endif
import TsumigeyaCore

struct TranslationToolWindow: View {
    static let windowID = "translation-tool"

    @Environment(AppStore.self) private var store: AppStore
    let gameID: String

    @State private var session: AssistanceSession?
    @State private var offline: OfflineSession?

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
                    if OfflineTarget.supports(game.gameEngine) {
                        session = nil
                        offline = store.offlineSession(for: game)
                    } else {
                        offline = nil
                        session = store.assistanceSession(for: game)
                    }
                }
            } else {
                ContentUnavailableView(
                    L("未找到对应游戏"),
                    systemImage: "character.bubble",
                    description: Text(L("请在主窗口中选择一款游戏后再打开游戏翻译。"))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.tsumigeyaCanvas)
            }
        }
        .frame(minWidth: 560, minHeight: 620)
        .tint(Color.tsumigeyaControlTint)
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

            if let activeSession, activeSession.project != nil {
                statusPill(for: activeSession)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color.tsumigeyaTopBar)
    }

    @ViewBuilder
    private func statusPill(for session: AssistanceSession) -> some View {
        if session.isTranslationActive && session.hasUnappliedTranslationChanges {
            HStack(spacing: 5) {
                Circle().fill(Color.orange).frame(width: 6, height: 6)
                Text(L("有新译文待更新"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color.orange.opacity(0.12), in: Capsule())
        } else if session.isTranslationActive {
            HStack(spacing: 5) {
                Circle().fill(Color.green).frame(width: 6, height: 6)
                Text(L("翻译已生效"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color.green.opacity(0.12), in: Capsule())
        } else {
            Text(L("未启用"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.tsumigeyaSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
        }
    }

    @ViewBuilder
    private func content(for game: GameRecord) -> some View {
        if let offline {
            OfflineAssistanceView(session: offline)
        } else if let activeSession = resolvedSession(for: game) {
            if activeSession.project?.module.translation != nil {
                TranslationWorkflowContent(session: activeSession)
            } else {
                ContentUnavailableView(
                    L("此引擎暂不支持内置翻译"),
                    systemImage: "character.bubble",
                    description: Text(activeSession.error ?? L("当前引擎尚未接入内置文本提取与翻译注入；可正常启动游玩，或自行放置汉化补丁。"))
                )
                .padding(.vertical, 40)
            }
        } else {
            ProgressView(L("正在识别游戏文本结构…"))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 60)
        }
    }
}

// MARK: - 三步引导式游戏翻译主流程

private struct TranslationWorkflowContent: View {
    @Bindable var session: AssistanceSession
    @Environment(AppStore.self) private var store: AppStore

    enum EntryFilter: String, CaseIterable, Identifiable {
        case all, untranslated, failed
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return L("全部")
            case .untranslated: return L("未翻译")
            case .failed: return L("失败")
            }
        }
    }

    @State private var query = ""
    @State private var entryFilter: EntryFilter = .all
    @State private var showServiceConfig = false
    @State private var showGlossary = false
    @State private var showEntries = false
    @State private var showAdvanced = false
    @State private var isDropTargeted = false
    @State private var selectedEntry: TranslationEntry?
    @State private var draftTarget = ""
    @State private var newTermSource = ""
    @State private var newTermTarget = ""
    @State private var confirmTranslate = false
    @State private var followGame = false
    @State private var onlyFailures = false
    @State private var confirmRestore = false
    #if canImport(Translation)
    @State private var appleConfig: TranslationSession.Configuration?
    @State private var applePendingOnlyFailures = false
    @State private var applePendingFollowGame = false
    #endif

    private var running: Bool { store.runningGames[session.game.id] != nil }
    private var entries: [TranslationEntry] { session.catalog?.entries ?? [] }
    private var glossary: [GlossaryTerm] { session.catalog?.glossary ?? [] }
    private var totalCount: Int { entries.count }
    private var completedCount: Int { session.catalog?.completed ?? 0 }
    private var failedCount: Int { entries.filter { $0.failure != nil }.count }
    private var remainingCount: Int { max(0, totalCount - completedCount) }

    private var filteredEntries: [TranslationEntry] {
        entries.filter { entry in
            switch entryFilter {
            case .all: break
            case .untranslated: if !entry.target.isEmpty { return false }
            case .failed: if entry.failure == nil { return false }
            }
            guard !query.isEmpty else { return true }
            return entry.source.localizedCaseInsensitiveContains(query)
                || entry.target.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let error = session.error {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.red.opacity(0.25)))
            }

            if !session.message.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: session.busy ? "hourglass" : "info.circle")
                        .foregroundStyle(.secondary)
                    Text(session.message)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
            }

            stepOnePrepareCard
            stepTwoTranslateCard
            stepThreeApplyCard
            advancedOptionsCard
        }
        .sheet(item: $selectedEntry) { entry in
            VStack(alignment: .leading, spacing: 14) {
                Text(L("修订译文")).font(.title3.bold())
                Text(entry.source)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, maxHeight: 150, alignment: .leading)
                    .padding(12)
                    .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8))
                TextEditor(text: $draftTarget)
                    .font(.body)
                    .frame(minHeight: 130)
                    .padding(6)
                    .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.tsumigeyaBorder))
                Text(L("控制符和占位符必须原样保留（语序可调整）。清空译文后会重新纳入待翻译范围。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button(L("取消")) { selectedEntry = nil }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(L("保存修订")) {
                        session.edit(source: entry.source, target: draftTarget)
                        if session.error == nil { selectedEntry = nil }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
                if let error = session.error {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            .padding(24)
            .frame(width: 600)
            .background(Color.tsumigeyaCanvas)
        }
        .confirmationDialog(L("开始自动翻译？"), isPresented: $confirmTranslate) {
            Button(L("开始翻译")) {
                startTranslation(onlyFailures: onlyFailures, followGame: followGame)
            }
        } message: {
            Text(confirmTranslateMessage)
        }
        #if canImport(Translation)
        .translationTask(appleConfig) { trSession in
            let box = AppleTranslationSessionBox(session: trSession)
            let onlyFail = applePendingOnlyFailures
            let follow = applePendingFollowGame
            guard let initialPending = session.beginAppleOfflineSession(onlyFailures: onlyFail, followGame: follow) else { return }
            let startedAt = Date()
            var finishedInRun = 0
            let chunkSize = 24
            var idx = 0
            var processed = 0
            var failureMessage: String?
            while idx < initialPending.count && !Task.isCancelled {
                if !session.busy || !session.isCurrent { break }
                let end = min(idx + chunkSize, initialPending.count)
                let slice = Array(initialPending[idx..<end])
                idx = end
                let protected = slice.map { TranslationTokens.protectForMT($0.source) }
                do {
                    let inputs = protected.map(\.0)
                    let outputs: [String] = try await Task.detached {
                        var list: [String] = []
                        list.reserveCapacity(inputs.count)
                        for text in inputs {
                            let response = try await box.session.translate(text)
                            list.append(response.targetText)
                        }
                        return list
                    }.value
                    processed += slice.count
                    finishedInRun += slice.count
                    let ok = session.commitAppleOfflineBatch(
                        slice: slice,
                        protectedTokens: protected.map(\.1),
                        rawOutputs: outputs,
                        processed: processed,
                        totalInPass: initialPending.count,
                        startedAt: startedAt,
                        finishedInRun: finishedInRun,
                        followGame: follow
                    )
                    if !ok { break }
                } catch {
                    if !Task.isCancelled { failureMessage = error.localizedDescription }
                    break
                }
            }
            session.finishAppleOfflineSession(cancelled: Task.isCancelled, failure: failureMessage)
        }
        #endif
        .confirmationDialog(L("移除全部注入入口？"), isPresented: $confirmRestore) {
            Button(L("恢复原始入口"), role: .destructive) { session.restore() }
        } message: {
            Text(L("将移除游戏入口中的辅助脚本（会同时关闭翻译与修改器），启动器内保存的译文不会丢失。"))
        }
    }

    // MARK: - 第 1 步：准备游戏文本

    private var stepOnePrepareCard: some View {
        let done = totalCount > 0
        return stepCard(
            number: 1,
            done: done,
            title: L("准备游戏文本"),
            subtitle: done
                ? String(format: L("已载入 %lld 条去重文本（已译 %lld 条）"), Int64(totalCount), Int64(completedCount))
                : L("从游戏提取原文用于 AI 翻译，或直接导入／拖入现成译文 JSON（支持 MTool 格式）。")
        ) {
            HStack(spacing: 10) {
                Button {
                    session.extract()
                } label: {
                    Label(done ? L("重新提取文本") : L("提取游戏文本"), systemImage: "doc.text.magnifyingglass")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(done ? Color.primary : Color.tsumigeyaPrimaryLabel)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(
                            done ? Color.tsumigeyaSurface : Color.tsumigeyaPrimaryFill,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(done ? Color.tsumigeyaBorder : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .disabled(session.busy)

                Button {
                    importFile()
                } label: {
                    Label(L("导入现成译文…"), systemImage: "square.and.arrow.down")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .disabled(session.busy)
            }

            Text(L("支持拖入 MTool（ManualTransFile.json）、ParaTranz JSON 或 CSV/TSV 译文文件，自动跳过空译文。"))
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Color.tsumigeyaLink : Color.clear,
                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                )
        )
        .dropDestination(for: URL.self) { urls, _ in
            guard !session.busy,
                  let fileURL = urls.first(where: { $0.isFileURL && ["json", "csv", "tsv"].contains($0.pathExtension.lowercased()) }) else {
                return false
            }
            session.importFile(fileURL)
            return true
        } isTargeted: { targeted in
            withAnimation(.easeInOut(duration: 0.14)) { isDropTargeted = targeted }
        }
    }

    // MARK: - 第 2 步：AI 自动翻译、术语表与校对

    private var stepTwoTranslateCard: some View {
        let done = totalCount > 0 && completedCount > 0
        let pct = totalCount > 0 ? Int((Double(completedCount) / Double(totalCount)) * 100) : 0

        return stepCard(
            number: 2,
            done: done,
            title: L("翻译与校对"),
            subtitle: totalCount == 0
                ? L("完成第 1 步后，可用 AI 自动翻译，或直接查看并修订已导入的译文。")
                : String(format: L("进度 %lld%%（已翻 %lld / %lld，失败 %lld）"), Int64(pct), Int64(completedCount), Int64(totalCount), Int64(failedCount))
        ) {
            if totalCount > 0 {
                ProgressView(value: Double(completedCount), total: Double(max(totalCount, 1)))
                    .progressViewStyle(.linear)
            }

            // 翻译引擎切换 + 就绪状态行
            HStack(spacing: 8) {
                Circle()
                    .fill(session.isServiceConfigured ? Color.green : Color.tsumigeyaCaution)
                    .frame(width: 6.5, height: 6.5)
                Picker(L("翻译引擎"), selection: $session.service.backend) {
                    ForEach(TranslationBackend.allCases) { backend in
                        Text(backend.title).tag(backend)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: 190)
                .disabled(session.busy)

                Text(engineStatusSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer()
                Button(showServiceConfig ? L("收起配置") : L("配置")) {
                    withAnimation(.easeInOut(duration: 0.16)) { showServiceConfig.toggle() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

            if showServiceConfig {
                serviceConfigForm
            }

            // 主翻译动作
            HStack(spacing: 10) {
                if session.busy {
                    ProgressView().controlSize(.small)
                    Button(L("暂停翻译")) {
                        session.pause()
                        #if canImport(Translation)
                        if session.service.backend == .apple { appleConfig = nil }
                        #endif
                    }
                    .buttonStyle(.bordered)
                } else {
                    let canTranslate = totalCount > 0 && remainingCount > 0 && session.isServiceConfigured
                    Button {
                        followGame = false
                        onlyFailures = false
                        confirmTranslate = true
                    } label: {
                        Label(
                            completedCount == 0
                                ? (session.service.backend == .ai ? L("开始 AI 翻译") : L("开始机翻"))
                                : (remainingCount > 0
                                   ? String(format: L("继续翻译剩余 %lld 条"), Int64(remainingCount))
                                   : L("已全部翻译")),
                            systemImage: session.service.backend == .ai ? "sparkles" : "translate"
                        )
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(canTranslate ? Color.tsumigeyaPrimaryLabel : Color.secondary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(
                            canTranslate ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(canTranslate ? Color.clear : Color.tsumigeyaBorder)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canTranslate)

                    if failedCount > 0 {
                        Button(String(format: L("重试失败（%lld）"), Int64(failedCount))) {
                            followGame = false
                            onlyFailures = true
                            confirmTranslate = true
                        }
                        .buttonStyle(.bordered)
                        .disabled(!session.isServiceConfigured)
                    }

                    if session.isTranslationActive {
                        Button {
                            followGame = true
                            onlyFailures = false
                            confirmTranslate = true
                        } label: {
                            Label(L("边玩边补译"), systemImage: "waveform.path.ecg")
                        }
                        .buttonStyle(.bordered)
                        .disabled(!session.isServiceConfigured)
                        .help(L("游玩时自动捕获未提前提取到的动态文本并补译"))
                    }
                }
            }

            // 术语表（人名/地名/技能名统一）
            if totalCount > 0 {
                DisclosureGroup(
                    isExpanded: $showGlossary,
                    content: {
                        glossaryEditor
                            .padding(.top, 8)
                    },
                    label: {
                        HStack(spacing: 6) {
                            Text(L("专有名词术语表"))
                                .font(.callout.weight(.medium))
                            Text(String(format: L("共 %lld 条"), Int64(glossary.count)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                )
            }

            // 词条浏览与校对
            if totalCount > 0 {
                DisclosureGroup(
                    isExpanded: $showEntries,
                    content: {
                        entryBrowser
                            .padding(.top, 8)
                    },
                    label: {
                        HStack(spacing: 6) {
                            Text(L("浏览与修订译文"))
                                .font(.callout.weight(.medium))
                            Text(String(format: L("共 %lld 条"), Int64(totalCount)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                )
            }
        }
    }

    private var serviceConfigForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch session.service.backend {
            case .apple:
                Text(L("使用 macOS 系统内置离线翻译，完全免费、无需密钥和联网；首次使用某语言对时系统会自动提示下载语言包。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    LabeledContent(L("源语言")) {
                        Picker(L("源语言"), selection: $session.service.sourceLanguage) {
                            Text(L("日语 (ja)")).tag("ja")
                            Text(L("英语 (en)")).tag("en")
                            Text(L("韩语 (ko)")).tag("ko")
                        }
                        .labelsHidden()
                        .frame(width: 130)
                    }
                    LabeledContent(L("目标语言")) {
                        TextField("", text: $session.service.targetLanguage)
                            .formFieldStyle()
                    }
                }
                Button(L("保存设置")) { session.saveService() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

            case .google:
                Text(L("免密钥免费在线机翻，适合快速通篇机翻预览；支持多路并发加速。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    LabeledContent(L("源语言")) {
                        Picker(L("源语言"), selection: $session.service.sourceLanguage) {
                            Text(L("自动检测")).tag("auto")
                            Text(L("日语 (ja)")).tag("ja")
                            Text(L("英语 (en)")).tag("en")
                            Text(L("韩语 (ko)")).tag("ko")
                        }
                        .labelsHidden()
                        .frame(width: 130)
                    }
                    LabeledContent(L("目标语言")) {
                        TextField("", text: $session.service.targetLanguage)
                            .formFieldStyle()
                    }
                }
                Stepper(
                    String(format: L("并发数：%lld"), Int64(session.service.clampedConcurrency)),
                    value: $session.service.concurrency,
                    in: 1...8
                )
                .font(.caption)
                HStack(spacing: 10) {
                    Button(L("保存设置")) { session.saveService() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button(session.isTestingService ? L("正在测试…") : L("测试连接")) {
                        session.testService()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(session.isTestingService)
                }

            case .deepl:
                HStack(spacing: 8) {
                    Text(L("快捷预设")).font(.caption).foregroundStyle(.secondary)
                    Menu(L("选择 DeepL 节点…")) {
                        Button("DeepL Free API") {
                            session.service.endpoint = "https://api-free.deepl.com/v2/translate"
                            session.service.concurrency = 4
                            session.service.batchSize = 20
                            session.endpointChanged()
                        }
                        Button("DeepL Pro API") {
                            session.service.endpoint = "https://api.deepl.com/v2/translate"
                            session.service.concurrency = 6
                            session.service.batchSize = 25
                            session.endpointChanged()
                        }
                        Button(L("DeepLX (本机免密)")) {
                            session.service.endpoint = "http://127.0.0.1:1188/translate"
                            session.service.concurrency = 4
                            session.service.batchSize = 10
                            session.endpointChanged()
                        }
                    }
                    .controlSize(.small)
                }
                LabeledContent(L("接口完整地址")) {
                    TextField("https://api-free.deepl.com/v2/translate", text: $session.service.endpoint)
                        .formFieldStyle()
                        .onChange(of: session.service.endpoint) { _, _ in session.endpointChanged() }
                }
                LabeledContent(L("目标语言")) {
                    TextField("", text: $session.service.targetLanguage)
                        .formFieldStyle()
                }
                LabeledContent(L("API 密钥")) {
                    SecureField(L("本机 DeepLX 可留空"), text: $session.key)
                        .formFieldStyle()
                }
                HStack(spacing: 16) {
                    Stepper(
                        String(format: L("并发数：%lld"), Int64(session.service.clampedConcurrency)),
                        value: $session.service.concurrency,
                        in: 1...16
                    )
                    .font(.caption)
                    Stepper(
                        String(format: L("每批条数：%lld"), Int64(session.service.clampedBatchSize)),
                        value: $session.service.batchSize,
                        in: 1...40
                    )
                    .font(.caption)
                }
                HStack(spacing: 10) {
                    Button(L("保存接口与密钥")) { session.saveService() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button(session.isTestingService ? L("正在测试…") : L("测试连接")) {
                        session.testService()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(session.isTestingService || session.service.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

            case .ai:
                HStack(spacing: 8) {
                    Text(L("快捷预设"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Menu(L("选择常用服务商…")) {
                        ForEach(TranslationProviderPreset.all) { preset in
                            Button(preset.name) {
                                session.applyPreset(preset)
                            }
                        }
                    }
                    .controlSize(.small)
                    Spacer()
                    Button(session.isFetchingModels ? L("获取中…") : L("获取模型列表")) {
                        session.fetchModels()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(session.isFetchingModels || session.service.url == nil)
                }

                LabeledContent(L("接口完整地址")) {
                    TextField("https://api.deepseek.com/v1/chat/completions", text: $session.service.endpoint)
                        .formFieldStyle()
                        .onChange(of: session.service.endpoint) { _, _ in session.endpointChanged() }
                }
                LabeledContent(L("模型名称")) {
                    HStack(spacing: 6) {
                        TextField("deepseek-chat", text: $session.service.model)
                            .formFieldStyle()
                        if !session.availableModels.isEmpty {
                            Menu {
                                ForEach(session.availableModels.prefix(40), id: \.self) { m in
                                    Button(m) { session.service.model = m }
                                }
                            } label: {
                                Image(systemName: "chevron.down.circle")
                            }
                            .menuStyle(.borderlessButton)
                            .frame(width: 24)
                        }
                    }
                }
                LabeledContent(L("目标语言")) {
                    TextField("", text: $session.service.targetLanguage)
                        .formFieldStyle()
                }
                LabeledContent(L("接口密钥")) {
                    SecureField(L("本机服务可留空"), text: $session.key)
                        .formFieldStyle()
                }
                HStack(spacing: 16) {
                    Stepper(
                        String(format: L("并发数：%lld"), Int64(session.service.clampedConcurrency)),
                        value: $session.service.concurrency,
                        in: 1...16
                    )
                    .font(.caption)
                    Stepper(
                        String(format: L("每批条数：%lld"), Int64(session.service.clampedBatchSize)),
                        value: $session.service.batchSize,
                        in: 1...40
                    )
                    .font(.caption)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("自定义风格提示词（可选，例如指定口吻、人称或专有名词习惯）"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField(L("留空则使用内置日系 RPG / Galgame 本地化规范"), text: $session.service.customPrompt)
                        .formFieldStyle()
                }
                HStack(spacing: 10) {
                    Button(L("保存接口与密钥")) { session.saveService() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button(session.isTestingService ? L("正在测试…") : L("测试连接")) {
                        session.testService()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(session.isTestingService || session.service.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if session.isTestingService {
                        ProgressView().controlSize(.small)
                    }
                }
                Text(L("兼容 OpenAI 聊天补全接口，远程需 HTTPS、本机允许 HTTP。密钥仅存系统钥匙串，所有游戏共用。"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let status = session.serviceTestStatus {
                Label(status.text, systemImage: status.ok ? "checkmark.circle.fill" : "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(status.ok ? .green : .orange)
                    .textSelection(.enabled)
            }
        }
        .padding(12)
        .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
        .disabled(session.busy)
    }

    private var glossaryEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    session.generateGlossary()
                } label: {
                    Label(session.isGeneratingGlossary ? L("正在提取术语…") : L("AI 自动提取术语表"), systemImage: "wand.and.stars")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(session.busy || !session.isServiceConfigured)

                Text(L("翻译前先统一角色名、地名与技能名，避免前后译名不一致。"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                TextField(L("原文（如 勇者）"), text: $newTermSource)
                    .formFieldStyle()
                TextField(L("译文（如 勇者）"), text: $newTermTarget)
                    .formFieldStyle()
                Button(L("添加")) {
                    session.addGlossaryTerm(source: newTermSource, target: newTermTarget)
                    if session.error == nil {
                        newTermSource = ""
                        newTermTarget = ""
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(session.busy || newTermSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || newTermTarget.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if !glossary.isEmpty {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(glossary.prefix(60)) { term in
                        HStack(spacing: 8) {
                            Text(term.source).font(.caption.weight(.medium)).lineLimit(1)
                            Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.tertiary)
                            Text(term.target).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            if let note = term.note, !note.isEmpty {
                                Text("(\(note))").font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                            }
                            Spacer()
                            Button {
                                session.removeGlossaryTerm(source: term.source)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                            .disabled(session.busy)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
            }
        }
    }

    private var entryBrowser: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField(L("搜索原文或译文"), text: $query)
                    .formFieldStyle()
                HStack(spacing: 4) {
                    ForEach(EntryFilter.allCases) { f in
                        let active = entryFilter == f
                        Button(f.title) { entryFilter = f }
                            .buttonStyle(.plain)
                            .font(.caption)
                            .foregroundStyle(active ? Color.tsumigeyaPrimaryLabel : .secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(active ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface, in: Capsule())
                            .overlay(Capsule().strokeBorder(active ? Color.clear : Color.tsumigeyaBorder))
                    }
                }
            }

            Text(String(format: L("匹配 %lld 条，显示前 100 条"), Int64(filteredEntries.count)))
                .font(.caption2)
                .foregroundStyle(.tertiary)

            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(Array(filteredEntries.prefix(100))) { entry in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.source)
                            .font(.callout)
                            .lineLimit(3)
                            .textSelection(.enabled)
                        Text(entry.target.isEmpty ? L("尚未翻译") : entry.target)
                            .font(.callout)
                            .foregroundStyle(entry.target.isEmpty ? .tertiary : .secondary)
                            .lineLimit(3)
                            .textSelection(.enabled)
                        if let failure = entry.failure {
                            Text(failure).font(.caption).foregroundStyle(.red)
                        }
                        HStack {
                            Text(entry.contexts.prefix(2).joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                            Spacer()
                            Button(L("修订")) {
                                draftTarget = entry.target
                                selectedEntry = entry
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(session.busy)
                        }
                    }
                    .padding(10)
                    .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
                }
            }
        }
    }

    // MARK: - 第 3 步：应用到游戏与游戏内显示控制

    private var stepThreeApplyCard: some View {
        let active = session.isTranslationActive
        let needsUpdate = session.hasUnappliedTranslationChanges
        let done = active && !needsUpdate

        return stepCard(
            number: 3,
            done: done,
            title: L("应用到游戏"),
            subtitle: active
                ? (needsUpdate
                   ? L("检测到新的译文或排版改动，更新后即可生效（游戏内按 ⇧F9 可随时切换译文/双语/原文）。")
                   : L("已写入游戏入口，离线启动即可看到译文（游戏内按 ⇧F9 随时切换译文/双语/原文）。"))
                : L("一键写入游戏即可离线显示译文；首次启用需先关闭游戏。")
        ) {
            // 常用游戏内显示选项
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    HStack(spacing: 6) {
                        Text(L("显示模式")).font(.caption).foregroundStyle(.secondary)
                        Picker(L("显示模式"), selection: $session.options.displayMode) {
                            Text(L("仅译文")).tag("translated")
                            Text(L("双语对照")).tag("bilingual")
                            Text(L("仅原文")).tag("original")
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(width: 110)
                    }

                    HStack(spacing: 6) {
                        Text(L("字号")).font(.caption).foregroundStyle(.secondary)
                        Picker(L("译文字号补偿"), selection: $session.options.fontScale) {
                            Text("1.0").tag(1.0)
                            Text("0.94").tag(0.94)
                            Text("0.92").tag(0.92)
                            Text("0.88").tag(0.88)
                            Text("0.82").tag(0.82)
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(width: 82)
                    }

                    Toggle(L("自动换行"), isOn: $session.options.wordWrap)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }

                HStack(spacing: 8) {
                    Text(L("译文字体")).font(.caption).foregroundStyle(.secondary)
                    Picker(L("译文字体"), selection: $session.options.fontFamily) {
                        Text(L("系统默认（PingFang SC）")).tag("")
                        Text("PingFang SC").tag("PingFang SC")
                        Text("Hiragino Sans GB").tag("Hiragino Sans GB")
                        Text("Songti SC").tag("Songti SC")
                        Text("Kaiti SC").tag("Kaiti SC")
                        Text("Arial Unicode MS").tag("Arial Unicode MS")
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 210)
                }
            }
            .padding(10)
            .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

            if running && (!active || !session.hasUnappliedDictionaryOnly) {
                Label(L("修改启用状态或排版选项需先退出游戏；仅更新译文可直接热更新。"), systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                if !active {
                    let readyToApply = completedCount > 0
                    Button {
                        session.setTranslationEnabled(true)
                    } label: {
                        Label(L("启用并写入游戏"), systemImage: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(readyToApply ? Color.tsumigeyaPrimaryLabel : Color.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                readyToApply ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(readyToApply ? Color.clear : Color.tsumigeyaBorder)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(running || session.busy)
                } else if running && session.hasUnappliedDictionaryOnly {
                    Button {
                        session.hotUpdateTranslations()
                    } label: {
                        Label(L("热更新译文（无需重启）"), systemImage: "bolt.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.tsumigeyaPrimaryLabel)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.tsumigeyaPrimaryFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(session.busy)
                } else if needsUpdate {
                    Button {
                        session.setTranslationEnabled(true)
                    } label: {
                        Label(L("更新游戏内译文"), systemImage: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.tsumigeyaPrimaryLabel)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.tsumigeyaPrimaryFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(running || session.busy)

                    Button(L("关闭游戏内翻译")) {
                        session.setTranslationEnabled(false)
                    }
                    .buttonStyle(.bordered)
                    .disabled(running || session.busy)
                } else {
                    Label(L("已生效"), systemImage: "checkmark.circle.fill")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.green)

                    Spacer()

                    Button(L("关闭游戏内翻译")) {
                        session.setTranslationEnabled(false)
                    }
                    .buttonStyle(.bordered)
                    .disabled(running || session.busy)
                }
            }
        }
    }

    // MARK: - 更多选项（导出 / 还原）

    private var advancedOptionsCard: some View {
        DisclosureGroup(
            isExpanded: $showAdvanced,
            content: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Button {
                            exportFile(includeUntranslated: false)
                        } label: {
                            Label(L("导出译文 JSON…"), systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.bordered)
                        .disabled(completedCount == 0 || session.busy)

                        Button {
                            exportFile(includeUntranslated: true)
                        } label: {
                            Label(L("导出 MTool 待译模板…"), systemImage: "doc.badge.arrow.up")
                        }
                        .buttonStyle(.bordered)
                        .disabled(totalCount == 0 || session.busy)

                        Button(L("重新读取")) {
                            session.reload()
                        }
                        .buttonStyle(.bordered)
                        .disabled(session.busy)

                        Spacer()

                        if session.installed {
                            Button(L("彻底还原原始入口"), role: .destructive) {
                                confirmRestore = true
                            }
                            .buttonStyle(.bordered)
                            .disabled(running || session.busy)
                        }
                    }
                }
                .padding(.top, 10)
            },
            label: {
                Text(L("更多选项（导出与还原）"))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        )
        .padding(14)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    // MARK: - 统一步骤卡片外壳

    private func stepCard<Content: View>(
        number: Int,
        done: Bool,
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    Circle()
                        .fill(done ? Color.green.opacity(0.16) : Color.tsumigeyaSurface)
                        .frame(width: 24, height: 24)
                        .overlay(Circle().strokeBorder(done ? Color.green.opacity(0.45) : Color.tsumigeyaBorder))
                    if done {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.green)
                    } else {
                        Text("\(number)")
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private var engineStatusSummary: String {
        switch session.service.backend {
        case .apple:
            return String(format: L("离线免费 → %@"), session.service.targetLanguage)
        case .google:
            return String(format: L("免费在线 → %@"), session.service.targetLanguage)
        case .deepl:
            return session.isServiceConfigured
                ? String(format: L("已就绪 → %@"), session.service.targetLanguage)
                : L("请先配置 DeepL / DeepLX 地址")
        case .ai:
            return session.isServiceConfigured
                ? String(format: L("%@ → %@（%lld 并发）"), session.service.model, session.service.targetLanguage, Int64(session.service.clampedConcurrency))
                : L("尚未配置（也可切换免密机翻或直接导入译文）")
        }
    }

    private var confirmTranslateMessage: String {
        switch session.service.backend {
        case .apple:
            return L("将使用 macOS 系统离线翻译（免费，无需联网；首次使用某语言对可能提示下载语言包）。已完成条目不会重复翻译。")
        case .google:
            return L("待翻译文本将发送至免费 Google 翻译接口，已完成条目不会重复请求。")
        case .deepl:
            return L("待翻译文本将发送至已配置的 DeepL / DeepLX 接口，已完成条目不会重复请求。")
        case .ai:
            return L("待翻译文本将发送至已配置的 AI 接口（可能产生费用），已完成条目不会重复请求。")
        }
    }

    private func startTranslation(onlyFailures: Bool, followGame: Bool) {
        if session.service.backend == .apple {
            #if canImport(Translation)
            applePendingOnlyFailures = onlyFailures
            applePendingFollowGame = followGame
            let srcID = session.service.sourceLanguage == "auto" ? "ja" : session.service.sourceLanguage
            let dstID = TranslationLanguageCodes.appleIdentifier(session.service.targetLanguage)
            let src = Locale.Language(identifier: srcID)
            let dst = Locale.Language(identifier: dstID)
            if appleConfig == nil || appleConfig?.source != src || appleConfig?.target != dst {
                appleConfig = TranslationSession.Configuration(source: src, target: dst)
            } else {
                appleConfig?.invalidate()
            }
            #else
            session.error = L("当前系统不支持 Apple 离线翻译。")
            #endif
        } else {
            session.translate(onlyFailures: onlyFailures, followGame: followGame)
        }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .commaSeparatedText, .tabSeparatedText]
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            session.importFile(url)
        }
    }

    private func exportFile(includeUntranslated: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = includeUntranslated ? "ManualTransFile.json" : "translations.json"
        if panel.runModal() == .OK, let url = panel.url {
            session.exportFile(url, includeUntranslated: includeUntranslated)
        }
    }
}
