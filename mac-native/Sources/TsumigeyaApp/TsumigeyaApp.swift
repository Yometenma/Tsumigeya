// Tsumigeya 原生版入口（SwiftUI）：主窗口、独立设置窗口与可悬浮停靠的翻译/辅助工具窗共用同一个 AppStore。
// `@main` 与 `main.swift` 的顶层语句互斥，所以 CLI 是另一个 executable target，两者共用 `TsumigeyaCore`。
import SwiftUI
import TsumigeyaCore

@main
struct TsumigeyaApp: App {
    /// 全局 store（一次创建，整个 app 生命周期共用）。
    @State private var store = AppStore()

    init() {
        let args = CommandLine.arguments
        DevLocalizationBridge.installIfNeeded()
        guard let idx = args.firstIndex(of: "--snapshot") else { return }
        let outDir = idx + 1 < args.count
            ? args[idx + 1]
            : FileManager.default.temporaryDirectory.path + "/tsmg-ui"

        let box = SnapshotResultBox()
        Task { @MainActor in
            box.value = await UISnapshot.render(to: outDir)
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
    }

    var body: some Scene {
        WindowGroup(L("游戏库")) {
            RootView()
                .environment(store)
                .environment(\.locale, store.interfaceLocale)
                .id(store.interfaceLanguage.settingValue)
                .frame(minWidth: 880, minHeight: 620)
                .containerBackground(Color.tsumigeyaCanvas, for: .window)
        }
        .defaultSize(width: 1220, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(L("关于 Tsumigeya")) {
                    AboutPanel.show()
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
            }
        }

        // macOS 原生独立设置窗口（⌘, 呼出），修改配置不再顶掉游戏库。
        Settings {
            SettingsPage()
                .environment(store)
                .environment(\.locale, store.interfaceLocale)
                .id(store.interfaceLanguage.settingValue)
                .frame(minWidth: 720, idealWidth: 820, minHeight: 540, idealHeight: 660)
        }

        // 独立的翻译与实时辅助工具窗，可停靠在运行中的游戏窗口旁。
        WindowGroup(L("翻译与辅助"), id: AssistToolWindow.windowID, for: AssistWindowTarget.self) { $target in
            AssistToolWindow(target: target)
                .environment(store)
                .environment(\.locale, store.interfaceLocale)
                .id("\(store.interfaceLanguage.settingValue)-\(target.gameID)")
                .containerBackground(Color.tsumigeyaCanvas, for: .window)
        } defaultValue: {
            AssistWindowTarget(gameID: store.games.first?.id ?? "")
        }
        .defaultSize(width: 560, height: 740)
    }
}

// MARK: - 关于面板

@MainActor
enum AboutPanel {
    static func show() {
        NSApplication.shared.orderFrontStandardAboutPanel(nil)
    }
}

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
