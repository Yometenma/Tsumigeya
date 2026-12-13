// 全局设置的读、写与即时副作用（界面语言切换、外观应用）。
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

    /// 读设置。同步读盘；冷启动走 `readSettings(dataDir:)` + `applySettings(_:)`，这个入口留给快照验收这类已在主线程的场景。
    func loadSettings() {
        applySettings(Self.readSettings(dataDir: dataDir))
    }

    /// 读 `global-settings.json`（会读盘，不要在 `@MainActor` 上直接调）。无文件或损坏 → 空字典，各项回落默认值。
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
        refreshWineExternalBackends()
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

    /// 写一个设置（立刻落盘）。设置是离散开关，改完就期望生效，攒着等保存按钮与 mac 惯例不符。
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

    private func applySettingSideEffect(_ key: SettingsGroups.Key, _ value: JSONValue) {
        if key == .appearance {
            applyAppearance()
        } else if key == .wineDefaultBackend || key == .wineCustomPath {
            refreshWineExternalBackends()
            winePrefixSizes.removeAll()
            wineInstalledRuntimes.removeAll()
            wineD3D12HintGames.removeAll()
            for game in games where game.gameEngine == "wine" {
                invalidateGameFeatures(id: game.id)
            }
        }
    }

    /// 把外观设置应用到 app（启动时调一次）。使用 `NSApplication.shared` 避免早于 `NSApp` 初始化崩溃。
    func applyAppearance() {
        let mode = settingString(.appearance)
        let app = NSApplication.shared
        switch mode {
        case "light": app.appearance = NSAppearance(named: .aqua)
        case "dark": app.appearance = NSAppearance(named: .darkAqua)
        default: app.appearance = nil
        }
    }

    func checkForUpdates() {
        guard !isCheckingUpdate else { return }
        isCheckingUpdate = true
        appUpdateError = nil
        let current = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"
        Task {
            do {
                let status = try await AppUpdateChecker.checkLatest(currentVersion: current, platform: .macOS)
                appUpdateStatus = status
            } catch {
                appUpdateError = error.localizedDescription
            }
            isCheckingUpdate = false
        }
    }
}
