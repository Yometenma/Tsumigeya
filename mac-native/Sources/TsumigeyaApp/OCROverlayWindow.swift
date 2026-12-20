// 屏幕 OCR 悬浮翻译窗：面向 Wine / Unity / WolfRPG 等无法代码注入的游戏。
// 通过可拖拽的透明选区框捕获对话区域，结合防抖去重与现有翻译服务（含 Apple 离线翻译）实时显示译文。
import AppKit
import AVFoundation
import Observation
import SwiftUI
import Translation
import TsumigeyaCore

// Swift 6 严格并发下 TranslationSession 非 Sendable；仅单条串行调用。
private struct OCRAppleTranslationSessionBox: @unchecked Sendable {
    let session: TranslationSession
}

@MainActor
@Observable
final class OCROverlayController {
    var isMonitoring = false
    var isRegionVisible = true
    var isRegionLocked = false
    var isAlwaysOnTop = true
    var showSourceText = true
    var showHistory = false
    var autoSpeakSource = false
    var language: ScreenOCRLanguage = .japanese
    var mergeCJKLines = true
    var intervalMs: Int = 550

    var currentSource = ""
    var currentTranslation = ""
    var isTranslating = false
    var errorMessage: String?
    var permissionGranted = ScreenOCREngine.hasPermission()

    private(set) var stabilizer = OCRStabilizer(stableFramesRequired: 2)
    var history: [OCRHistoryItem] { stabilizer.history }

    /// 当用户选择 Apple 离线机翻时，由视图上的 `.translationTask` 消费待翻译文本。
    var applePendingSource: String?
    var appleTranslationConfig: TranslationSession.Configuration?

    @ObservationIgnored private var regionPanel: OCRRegionPanel?
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var dataDir: String = ""
    @ObservationIgnored private let speechSynthesizer = AVSpeechSynthesizer()

    private static let savedFrameKey = "Tsumigeya.OCRRegionFrame"

    func attach(dataDir: String) {
        self.dataDir = dataDir
        permissionGranted = ScreenOCREngine.hasPermission()
        ensureRegionPanel()
        updateRegionPanelState()
    }

    func detach() {
        stopMonitoring()
        saveRegionFrame()
        regionPanel?.orderOut(nil)
        regionPanel = nil
    }

    func requestScreenPermission() {
        permissionGranted = ScreenOCREngine.requestPermission()
        if !permissionGranted {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    func toggleMonitoring() {
        if isMonitoring {
            stopMonitoring()
        } else {
            startMonitoring()
        }
    }

    func startMonitoring() {
        permissionGranted = ScreenOCREngine.hasPermission()
        guard permissionGranted else {
            errorMessage = ScreenOCRError.permissionDenied.localizedDescription
            return
        }
        errorMessage = nil
        ensureRegionPanel()
        updateRegionPanelState()
        isMonitoring = true
        monitorTask?.cancel()
        monitorTask = Task { [weak self] in
            while let self, !Task.isCancelled, self.isMonitoring {
                await self.captureTick(immediate: false)
                let delay = max(250, min(3000, self.intervalMs))
                try? await Task.sleep(for: .milliseconds(delay))
            }
        }
    }

    func stopMonitoring() {
        isMonitoring = false
        monitorTask?.cancel()
        monitorTask = nil
    }

    func recognizeOnce() {
        permissionGranted = ScreenOCREngine.hasPermission()
        guard permissionGranted else {
            errorMessage = ScreenOCRError.permissionDenied.localizedDescription
            return
        }
        errorMessage = nil
        ensureRegionPanel()
        Task { [weak self] in
            await self?.captureTick(immediate: true)
        }
    }

    func updateRegionPanelState() {
        ensureRegionPanel()
        guard let panel = regionPanel else { return }
        panel.ignoresMouseEvents = isRegionLocked
        panel.updateVisual(locked: isRegionLocked)
        if isRegionVisible {
            panel.orderFront(nil)
        } else {
            panel.orderOut(nil)
        }
    }

    func clearHistory() {
        stabilizer.clearHistory()
    }

    func resetDeduplication() {
        stabilizer.resetDeduplication()
    }

    func applyAppleTranslation(source: String, translated: String) {
        currentSource = source
        currentTranslation = translated
        isTranslating = false
        errorMessage = nil
        stabilizer.recordTranslation(source: source, translation: translated)
        if autoSpeakSource {
            speakText(source)
        }
    }

    func speakCurrentSource() {
        let text = currentSource.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        speakText(text)
    }

    func stopSpeaking() {
        if speechSynthesizer.isSpeaking {
            speechSynthesizer.stopSpeaking(at: .immediate)
        }
    }

    private func speakText(_ text: String) {
        stopSpeaking()
        let utterance = AVSpeechUtterance(string: text)
        switch language {
        case .japanese, .auto:
            utterance.voice = AVSpeechSynthesisVoice(language: "ja-JP")
        case .english:
            utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        }
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        speechSynthesizer.speak(utterance)
    }

    func applyAppleTranslationError(_ message: String) {
        isTranslating = false
        errorMessage = message
    }

    // MARK: - 内部采样与翻译

    private func captureTick(immediate: Bool) async {
        guard let panel = regionPanel else { return }
        saveRegionFrame()
        let rect = panel.frame
        let primaryHeight = NSScreen.screens.first?.frame.height ?? rect.maxY
        let scale = panel.screen?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0

        let lines: [String]
        do {
            lines = try await ScreenOCREngine.captureAndRecognize(
                appKitRect: rect,
                primaryScreenHeight: primaryHeight,
                scaleFactor: scale,
                language: language
            )
        } catch {
            errorMessage = error.localizedDescription
            if case ScreenOCRError.permissionDenied = error {
                permissionGranted = false
                stopMonitoring()
            }
            return
        }

        let emitted = immediate
            ? stabilizer.ingestImmediate(lines, mergeCJKLines: mergeCJKLines)
            : stabilizer.ingest(lines, mergeCJKLines: mergeCJKLines)

        guard let text = emitted else { return }
        await translateText(text)
    }

    private func translateText(_ source: String) async {
        currentSource = source
        errorMessage = nil

        let loaded: (settings: TranslationServiceSettings, key: String, raw: [String: JSONValue])
        do {
            loaded = try TranslationServiceStore.load(dataDir: dataDir)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        if loaded.settings.backend == .apple {
            isTranslating = true
            applePendingSource = source
            let srcID = loaded.settings.sourceLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
            let targetID = TranslationLanguageCodes.appleIdentifier(loaded.settings.targetLanguage)
            let sourceLang: Locale.Language? = srcID.isEmpty ? nil : Locale.Language(identifier: srcID)
            let targetLang = Locale.Language(identifier: targetID)
            if appleTranslationConfig == nil {
                appleTranslationConfig = TranslationSession.Configuration(source: sourceLang, target: targetLang)
            } else {
                appleTranslationConfig?.invalidate()
            }
            return
        }

        guard loaded.settings.isReadyForBackend else {
            errorMessage = L("请先在任意游戏的「游戏翻译」窗口配置并保存翻译服务（或切换为免费 Google / Apple 离线翻译）。")
            return
        }

        isTranslating = true
        let service = TranslationService(settings: loaded.settings, key: loaded.key)
        do {
            let translated = try await service.translate(source)
            currentTranslation = translated
            isTranslating = false
            stabilizer.recordTranslation(source: source, translation: translated)
        } catch {
            isTranslating = false
            errorMessage = error.localizedDescription
        }
    }

    private func ensureRegionPanel() {
        if regionPanel != nil { return }
        let frame = loadSavedRegionFrame()
        let panel = OCRRegionPanel(contentRect: frame)
        regionPanel = panel
    }

    private func loadSavedRegionFrame() -> NSRect {
        if let raw = UserDefaults.standard.string(forKey: Self.savedFrameKey) {
            let parsed = NSRectFromString(raw)
            if parsed.width >= 120, parsed.height >= 48 {
                return parsed
            }
        }
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = min(760, screen.width * 0.55)
        let h: CGFloat = 150
        return NSRect(
            x: screen.midX - w / 2,
            y: screen.minY + 110,
            width: w,
            height: h
        )
    }

    private func saveRegionFrame() {
        guard let frame = regionPanel?.frame else { return }
        UserDefaults.standard.set(NSStringFromRect(frame), forKey: Self.savedFrameKey)
    }
}

// MARK: - 透明可拖拽选区框（NSPanel）

private final class OCRRegionPanel: NSPanel {
    private let borderView = OCRRegionBorderView()

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        minSize = NSSize(width: 120, height: 48)
        contentView = borderView
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func updateVisual(locked: Bool) {
        borderView.isLocked = locked
        borderView.needsDisplay = true
    }
}

private final class OCRRegionBorderView: NSView {
    var isLocked = false

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let inset = bounds.insetBy(dx: 2, dy: 2)
        let path = NSBezierPath(roundedRect: inset, xRadius: 8, yRadius: 8)
        (isLocked ? NSColor.systemGreen.withAlphaComponent(0.05) : NSColor.controlAccentColor.withAlphaComponent(0.10)).setFill()
        path.fill()

        path.lineWidth = 2
        let pattern: [CGFloat] = isLocked ? [4, 4] : [8, 4]
        path.setLineDash(pattern, count: 2, phase: 0)
        (isLocked ? NSColor.systemGreen.withAlphaComponent(0.75) : NSColor.controlAccentColor.withAlphaComponent(0.9)).setStroke()
        path.stroke()
    }
}

// MARK: - 主悬浮字幕与控制窗口

struct OCROverlayWindow: View {
    static let windowID = "ocr-overlay"

    @Environment(AppStore.self) private var store: AppStore
    @State private var controller = OCROverlayController()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            controlBar

            if !controller.permissionGranted {
                permissionBanner
            }

            if let error = controller.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            subtitleCard

            if controller.showHistory {
                historySection
            }
        }
        .padding(14)
        .frame(minWidth: 480, minHeight: 210)
        .background(Color.tsumigeyaCanvas)
        .background(WindowLevelSetter(floating: controller.isAlwaysOnTop))
        .onAppear {
            controller.attach(dataDir: store.dataDir)
        }
        .onDisappear {
            controller.detach()
        }
        .translationTask(controller.appleTranslationConfig) { session in
            let box = OCRAppleTranslationSessionBox(session: session)
            guard let source = controller.applePendingSource, !source.isEmpty else { return }
            do {
                let response = try await box.session.translate(source)
                controller.applyAppleTranslation(source: source, translated: response.targetText)
            } catch {
                controller.applyAppleTranslationError(error.localizedDescription)
            }
        }
    }

    private var controlBar: some View {
        HStack(spacing: 8) {
            Button {
                controller.toggleMonitoring()
            } label: {
                Label(
                    controller.isMonitoring ? L("暂停监控") : L("开始监控"),
                    systemImage: controller.isMonitoring ? "pause.fill" : "play.fill"
                )
                .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(controller.isMonitoring ? .orange : .accentColor)

            Button {
                controller.recognizeOnce()
            } label: {
                Label(L("单次识别"), systemImage: "viewfinder")
                    .font(.system(size: 12))
            }
            .buttonStyle(.bordered)

            Picker("", selection: $controller.language) {
                ForEach(ScreenOCRLanguage.allCases) { lang in
                    Text(lang.title).tag(lang)
                }
            }
            .labelsHidden()
            .frame(width: 118)

            Spacer(minLength: 4)

            Toggle(isOn: $controller.isRegionVisible) {
                Image(systemName: controller.isRegionVisible ? "rectangle.dashed" : "eye.slash")
            }
            .toggleStyle(.button)
            .help(L("显示或隐藏识别选区框"))
            .onChange(of: controller.isRegionVisible) { _, _ in
                controller.updateRegionPanelState()
            }

            Toggle(isOn: $controller.isRegionLocked) {
                Image(systemName: controller.isRegionLocked ? "lock.fill" : "lock.open")
            }
            .toggleStyle(.button)
            .help(L("锁定选区框（鼠标穿透不挡点击）"))
            .onChange(of: controller.isRegionLocked) { _, _ in
                controller.updateRegionPanelState()
            }

            Toggle(isOn: $controller.isAlwaysOnTop) {
                Image(systemName: controller.isAlwaysOnTop ? "pin.fill" : "pin")
            }
            .toggleStyle(.button)
            .help(L("字幕窗口置顶"))

            Button {
                controller.speakCurrentSource()
            } label: {
                Image(systemName: "speaker.wave.2")
            }
            .buttonStyle(.bordered)
            .disabled(controller.currentSource.isEmpty)
            .help(L("朗读当前原文"))

            Toggle(isOn: $controller.autoSpeakSource) {
                Image(systemName: controller.autoSpeakSource ? "waveform.circle.fill" : "waveform.circle")
            }
            .toggleStyle(.button)
            .help(L("识别到新台词时自动朗读原文"))

            Toggle(isOn: $controller.showHistory) {
                Image(systemName: "clock.arrow.circlepath")
            }
            .toggleStyle(.button)
            .help(L("查看历史识别记录"))
        }
    }

    private var permissionBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(L("需要「屏幕录制」权限才能读取游戏画面文字（全部本地识别，不上传截图）。"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button(L("去授权")) {
                controller.requestScreenPermission()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(10)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var subtitleCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if controller.showSourceText && !controller.currentSource.isEmpty {
                Text(controller.currentSource)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
            }

            HStack(alignment: .top, spacing: 8) {
                if controller.currentTranslation.isEmpty {
                    Text(L("把透明虚线框拖到游戏对话框上方，点击「开始监控」或「单次识别」即可实时翻译。"))
                        .font(.system(size: 14))
                        .foregroundStyle(.tertiary)
                } else {
                    Text(controller.currentTranslation)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if controller.isTranslating {
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke))
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("最近记录"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !controller.history.isEmpty {
                    Button(L("清空")) {
                        controller.clearHistory()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(controller.history) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.source)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            Text(item.translation)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
            }
            .frame(maxHeight: 160)
        }
    }
}

private struct WindowLevelSetter: NSViewRepresentable {
    var floating: Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            view.window?.level = floating ? .floating : .normal
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            nsView.window?.level = floating ? .floating : .normal
        }
    }
}
