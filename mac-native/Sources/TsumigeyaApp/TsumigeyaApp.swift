// Tsumigeya 原生版入口（SwiftUI）：建 app、建窗口、把 store 注入进去，逻辑都在 `TsumigeyaCore`。
// `@main` 与 `main.swift` 的顶层语句互斥，所以 CLI 是另一个 executable target，两者共用 `TsumigeyaCore`。
import SwiftUI
import TsumigeyaCore

@main
struct TsumigeyaApp: App {
    /// 全局 store（一次创建，整个 app 生命周期共用）。用 `@State` 而不是每次 `init` 新建：重复创建会让
    /// 「窗口关了再开」时列表、运行状态、设置回到初始值。`AppStore` 是 `@Observable`，`@StateObject` 只服务 `ObservableObject`。
    @State private var store = AppStore()

    init() {
        // UI 快照模式：在无用户会话的 SSH 环境里验 UI 的唯一办法，`--snapshot <目录>` 渲染几张界面成 PNG 后退出，
        // 不带参数时正常启动不受影响。
        // 等待渲染完成必须让主线程继续跑 RunLoop：`App.init()` 本身在主线程，用信号量阻塞会让那个 `@MainActor`
        // 任务永远上不了主 actor，进程挂死且零输出。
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
            // 让主 RunLoop 退出等待（见下面的 run loop 轮询）
            CFRunLoopStop(CFRunLoopGetMain())
        }

        // 用 RunLoop 而不是信号量：它让主线程继续处理事件（包括那个 `@MainActor` 任务），而不是堵死。
        // 带 60 秒超时，渲染卡住时强制退出，不能永远挂着。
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
        // `WindowGroup` 必须带标题：macOS 上 `NavigationSplitView` sidebar 的 `navigationTitle` 不一定影响窗口标题
        // （那是 Scene 层的属性），不给标题会回落成 product name。窗口标题表达「这个窗口在看什么」，
        // 应用身份由 Dock / 菜单栏 / 关于面板表达。
        WindowGroup(L("游戏库")) {
            RootView()
                .environment(store)
                // 界面语言：`Text("…")` 按这个 locale 去 App 的 .lproj 取表。
                .environment(\.locale, store.interfaceLocale)
                // 切换语言后整棵视图重建一次：没订阅 store 的子视图否则会停在旧文案上。
                // 代价是当前选中项回到默认状态，属于可接受的取舍（切语言不是高频操作）。
                .id(store.interfaceLanguage.settingValue)
                // 窗口最小尺寸：两栏布局至少要这么宽才不挤
                .frame(minWidth: 1100, minHeight: 700)
        }
        // 单窗口（mac 惯例：启动器是一个工具，不需要多窗口）
        .defaultSize(width: 1180, height: 760)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(L("关于 Tsumigeya")) {
                    AboutPanel.show()
                }
            }
        }
    }
}

// MARK: - 关于面板

@MainActor
enum AboutPanel {
    /// 显示系统标准「关于」面板。
    /// 显示系统标准「关于」面板：它自动读 Info.plist 的版本号、应用名与图标，与系统一致。
    /// 用 `NSApplication.shared` 而不是 `NSApp`（隐式解包，`--snapshot` 这类未进入 app 生命周期的路径下是 nil）。
    static func show() {
        NSApplication.shared.orderFrontStandardAboutPanel(nil)
    }
}

// MARK: - 快照结果盒子

/// 跨并发域传快照结果。
/// 跨并发域传快照结果。`@unchecked Sendable`：内部只有两个简单值且用锁保护，
/// Foundation 的类型常缺 Sendable 标注。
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
