// Tsumigeya 原生版入口（SwiftUI）：主窗口、独立设置窗口与可悬浮停靠的翻译/辅助工具窗共用同一个 AppStore。
// `@main` 与 `main.swift` 的顶层语句互斥，所以 CLI 是另一个 executable target，两者共用 `TsumigeyaCore`。
import SwiftUI
import TsumigeyaCore

@main
struct TsumigeyaApp: App {
    /// 全局 store（一次创建，整个 app 生命周期共用）。
    @State private var store = AppStore()
    @Environment(\.openWindow) private var openWindow

    init() {
        DevLocalizationBridge.installIfNeeded()
        #if DEBUG
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--snapshot") else { return }
        let outDir = idx + 1 < args.count
            ? args[idx + 1]
            : FileManager.default.temporaryDirectory.path + "/tsmg-ui"

        let darkMode = !args.contains("--light")

        let box = SnapshotResultBox()
        Task { @MainActor in
            box.value = await UISnapshot.render(to: outDir, darkMode: darkMode)
            box.done = true
            CFRunLoopStop(CFRunLoopGetMain())
        }

        let deadline = Date().addingTimeInterval(60)
        while !box.done && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }

        if !box.done {
            print(L("❌ 快照渲染超时（60 秒）"))
            exit(1)
        }
        exit(box.value == 0 ? 0 : 1)
        #endif
    }

    var body: some Scene {
        WindowGroup("Tsumigeya") {
            RootView()
                .environment(store)
                .environment(\.locale, store.interfaceLocale)
                .id(store.interfaceLanguage.settingValue)
                .frame(minWidth: 880, minHeight: 620)
                .background(WindowTitleHider())
                .containerBackground(Color.tsumigeyaCanvas, for: .window)
        }
        .defaultSize(width: 1220, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(L("关于 Tsumigeya")) {
                    AboutPanel.show()
                }
                Button(L("检查更新…")) {
                    if !SparkleUpdaterBridge.shared.checkForUpdates() {
                        store.checkForUpdates()
                    }
                }
            }
            CommandGroup(after: .newItem) {
                Button(L("添加游戏…")) {
                    store.openAddGame()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button(L("批量入库…")) {
                    store.openBatchImport()
                }
            }
            CommandGroup(after: .toolbar) {
                Button(store.isCoverBlurEnabled ? L("取消模糊封面") : L("模糊封面")) {
                    store.toggleCoverBlur()
                }
                .keyboardShortcut("h", modifiers: [.command, .shift])

                Button(L("屏幕 OCR 翻译…")) {
                    openWindow(id: OCROverlayWindow.windowID)
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])
            }
        }

        // macOS 原生独立设置窗口（⌘, 呼出），修改配置不再顶掉游戏库。
        Settings {
            SettingsPage()
                .environment(store)
                .environment(\.locale, store.interfaceLocale)
                .id(store.interfaceLanguage.settingValue)
                .frame(minWidth: 720, idealWidth: 820, minHeight: 540, idealHeight: 680)
                .containerBackground(Color.tsumigeyaCanvas, for: .window)
        }

        // 独立「游戏翻译」窗口：与「游戏修改器」彻底分离，聚焦提取 / AI 翻译 / MTool 导入与写入。
        WindowGroup(L("游戏翻译"), id: TranslationToolWindow.windowID, for: String.self) { $gameID in
            TranslationToolWindow(gameID: gameID)
                .environment(store)
                .environment(\.locale, store.interfaceLocale)
                .id("\(store.interfaceLanguage.settingValue)-tr-\(gameID)")
                .containerBackground(Color.tsumigeyaCanvas, for: .window)
        } defaultValue: {
            store.games.first?.id ?? ""
        }
        .defaultSize(width: 600, height: 740)
        .windowResizability(.contentMinSize)

        // 独立「游戏修改器」窗口：一键开启游戏内修改器或实时数值扫描器。
        WindowGroup(L("游戏修改器"), id: TrainerToolWindow.windowID, for: String.self) { $gameID in
            TrainerToolWindow(gameID: gameID)
                .environment(store)
                .environment(\.locale, store.interfaceLocale)
                .id("\(store.interfaceLanguage.settingValue)-ch-\(gameID)")
                .containerBackground(Color.tsumigeyaCanvas, for: .window)
        } defaultValue: {
            store.games.first?.id ?? ""
        }
        .defaultSize(width: 580, height: 660)
        .windowResizability(.contentMinSize)

        // 独立「屏幕 OCR 翻译」悬浮窗：面向 Wine / Unity / WolfRPG 等非注入作品。
        Window(L("屏幕 OCR 翻译"), id: OCROverlayWindow.windowID) {
            OCROverlayWindow()
                .environment(store)
                .environment(\.locale, store.interfaceLocale)
                .id("\(store.interfaceLanguage.settingValue)-ocr")
                .containerBackground(Color.tsumigeyaCanvas, for: .window)
        }
        .defaultSize(width: 540, height: 240)
        .windowResizability(.contentMinSize)
    }
}

// MARK: - 隐藏主窗口系统标题文字（保留标准标题栏与拖拽区域）

private struct WindowTitleHider: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            view.window?.titleVisibility = .hidden
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            nsView.window?.titleVisibility = .hidden
        }
    }
}

// MARK: - 关于面板

@MainActor
enum AboutPanel {
    static func show() {
        NSApplication.shared.orderFrontStandardAboutPanel(nil)
    }
}

#if DEBUG
// MARK: - 快照结果盒子

final class SnapshotResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = 1
    private var _done = false

    var value: Int {
        get { lock.lock(); defer { lock.unlock() }; return _value }
        set { lock.lock(); defer { lock.unlock() }; _value = newValue }
    }

    var done: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _done }
        set { lock.lock(); defer { lock.unlock() }; _done = newValue }
    }
}
#endif
