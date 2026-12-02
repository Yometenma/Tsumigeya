// 全局设置的读、写与即时副作用；界面语言切换与外观应用也在这一层。
//
// 拆分自 `AppStore.swift`（纯搬运，行为不变）：设置是唯一「改完立刻落盘」的一类
// 状态，副作用集中在这里才好核对哪些键真的生效。
import Foundation
import AppKit
import TsumigeyaCore

@MainActor
extension AppStore {

    // MARK: - 设置读写

    /// 设置文件路径。
    private var settingsURL: URL {
        URL(fileURLWithPath: dataDir).appendingPathComponent("global-settings.json")
    }

    /// 读设置。
    ///
    /// ⚠️ **同步读盘**：冷启动那条路（`AppStore.load()`）不调这里 ——
    ///    它在后台用 `readSettings(dataDir:)` 读完、回主线程 `applySettings(_:)`。
    ///    这个入口留给快照验收这类「已经站在主线程、只要一份当前设置」的场景。
    func loadSettings() {
        applySettings(Self.readSettings(dataDir: dataDir))
    }

    /// 读 `global-settings.json`（**会读盘，不要在 `@MainActor` 上直接调**）。
    ///
    /// 没有文件或文件损坏 → 空字典（所有项回落到默认值）。
    nonisolated static func readSettings(dataDir: String) -> [String: JSONValue] {
        let url = URL(fileURLWithPath: dataDir).appendingPathComponent("global-settings.json")
        if case .loaded(let map) = JSONStore.load([String: JSONValue].self, from: url, quarantineCorrupt: false) {
            return map
        }
        return [:]
    }

    /// 把读好的设置装进状态，并立刻应用界面语言。
    func applySettings(_ loaded: [String: JSONValue]) {
        settings = loaded
        applyInterfaceLanguage(InterfaceLanguage.fromSetting(SettingsDefaults.string(.language, from: loaded)))
    }

    /// 给 SwiftUI 用的 locale：切换语言后视图重算，`Text` 才会去新语言的表里取文案。
    var interfaceLocale: Locale { interfaceLanguage.locale }

    /// 切换界面语言并把结果同步给 Core（诊断、错误、引擎说明都从那里取表）。
    func setInterfaceLanguage(_ language: InterfaceLanguage) {
        setSetting(.language, .string(language.settingValue))
        applyInterfaceLanguage(language)
    }

    private func applyInterfaceLanguage(_ language: InterfaceLanguage) {
        interfaceLanguage = language
        if ownsInterfaceLanguage { InterfaceLanguageStore.shared.language = language }
        // Core 里缓存过语言相关文案的类型由视图重建，这里不额外广播。
    }

    /// 读一个布尔设置。
    func settingBool(_ key: SettingsGroups.Key) -> Bool {
        SettingsDefaults.boolean(key, from: settings)
    }

    /// 读一个字符串设置。
    func settingString(_ key: SettingsGroups.Key) -> String {
        SettingsDefaults.string(key, from: settings)
    }

    /// 写一个设置（**立刻落盘**）。
    ///
    /// ⚠️ 立刻落盘而不是「点保存才写」：设置项是**离散的开关**，
    ///    用户改完就期望它生效。攒着等一个保存按钮反而是 mac 上少见的做法
    ///    （系统偏好设置也是改完立刻生效）。
    func setSetting(_ key: SettingsGroups.Key, _ value: JSONValue) {
        if [.metadataEndpoint, .metadataSearchEndpoint].contains(key), let address = value.stringValue,
           address.contains("?") || address.contains("@") || address.contains("#") {
            operationError = L("接口地址不能包含账号、密码、查询参数或片段。密钥请填入专用密钥框，不会保存到设置文件。")
            return
        }
        if key == .metadataSearchParameters, let text = value.stringValue,
           let object = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).objectValue,
           MetadataSearchService.containsSecret(object) {
            operationError = L("搜索附加参数不能包含密钥或令牌，请使用独立密钥框；未保存。"); return
        }
        var updated = settings
        if key == .metadataEndpoint, value != settings[key.rawValue] { updated.removeValue(forKey: SettingsGroups.Key.metadataLANEndpoint.rawValue) }
        if key == .metadataSearchEndpoint || key == .metadataSearchProvider, value != settings[key.rawValue] { updated.removeValue(forKey: SettingsGroups.Key.metadataSearchLANEndpoint.rawValue) }
        updated[key.rawValue] = value
        if let error = JSONStore.save(JSONValue.object(updated), to: settingsURL) {
            operationError = String(format: L("设置保存失败：%@"), "\(error)")
            return
        }
        settings = updated
        if [.metadataEndpoint, .metadataLANEndpoint, .metadataSearchEndpoint, .metadataSearchLANEndpoint, .metadataSearchProvider].contains(key) { metadata.cancelAll() }
        applySettingSideEffect(key, value)
    }

    /// 应用一个设置的**即时副作用**。
    ///
    /// ⚠️ 每个设置项的生效位置不同：
    ///    · `appearance` → 立刻改窗口外观（本函数负责）
    ///    · 其余 → 由各自的消费方在用到时读（启动、诊断、存档…）
    private func applySettingSideEffect(_ key: SettingsGroups.Key, _ value: JSONValue) {
        switch key {
        case .appearance:
            let mode = value.stringValue ?? "system"
            // ⚠️ 用 `NSApplication.shared` 而不是 `NSApp`（`NSApp` 是隐式解包，
            //    在某些初始化时机是 nil —— 见 `applyAppearance` 的注释）
            let app = NSApplication.shared
            switch mode {
            case "light":
                app.appearance = NSAppearance(named: .aqua)
            case "dark":
                app.appearance = NSAppearance(named: .darkAqua)
            default:
                // 跟随系统：置 nil（系统会自己决定）
                app.appearance = nil
            }
        default:
            // 其余项由各自的消费方读（见上面的注释）
            break
        }
    }

    /// 把外观设置应用到 app（启动时调一次）。
    ///
    /// ⚠️ 启动时也要应用：用户上次选了「深色」，这次打开就该是深色 ——
    ///    不能等他进设置页才生效。
    ///
    /// ⚠️⚠️ **`NSApp` 是隐式解包可选值，必须判空**（实测崩过一次）。
    ///
    ///    `AppKit` 里声明的是 `public let NSApp: NSApplication!` ——
    ///    它只在 `NSApplication.shared` 被访问过、且 app 已初始化后才非 nil。
    ///
    ///    **崩溃场景**：本文件的 `--snapshot` 模式在 `App.init()` 里就构造 `AppStore`
    ///    并调 `load()` → `applyAppearance()` → `NSApp.appearance = nil`
    ///    → **Fatal error: Unexpectedly found nil**。
    ///
    ///    用 `NSApplication.shared`（**不判空的懒加载属性**）比 `NSApp` 安全：
    ///    访问它会创建/返回共享实例，不会返回 nil。
    func applyAppearance() {
        let mode = settingString(.appearance)
        // ⚠️ 用 `NSApplication.shared` 而不是 `NSApp`（见上）
        let app = NSApplication.shared
        switch mode {
        case "light": app.appearance = NSAppearance(named: .aqua)
        case "dark": app.appearance = NSAppearance(named: .darkAqua)
        default: app.appearance = nil
        }
    }
}
