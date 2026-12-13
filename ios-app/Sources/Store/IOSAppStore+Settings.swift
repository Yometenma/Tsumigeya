import Foundation
import TsumigeyaCore

extension IOSAppStore {

    private var settingsURL: URL {
        URL(fileURLWithPath: dataDir, isDirectory: true).appendingPathComponent("global-settings.json")
    }

    func loadSettings() {
        guard !dataDir.isEmpty else { return }
        guard case .loaded(let raw) = JSONStore.load([String: JSONValue].self, from: settingsURL, quarantineCorrupt: false) else {
            InterfaceLanguageStore.shared.language = .system
            return
        }
        interfaceLanguage = InterfaceLanguage.fromSetting(raw["language"]?.stringValue)
        InterfaceLanguageStore.shared.language = interfaceLanguage

        if let pref = raw["metadataPreferredLanguage"]?.stringValue,
           let parsed = MetadataLanguage(rawValue: pref) {
            metadataPreferredLanguage = parsed
        }
        if let fb = raw["metadataFallbackLanguage"]?.stringValue,
           let parsed = MetadataLanguage(rawValue: fb) {
            metadataFallbackLanguage = parsed
        }
        if let ep = raw["translationEndpoint"]?.stringValue, !ep.isEmpty {
            translationEndpoint = ep
        }
        if let model = raw["translationModel"]?.stringValue, !model.isEmpty {
            translationModel = model
        }
        if let target = raw["translationTargetLanguage"]?.stringValue, !target.isEmpty {
            translationTargetLanguage = target
        }
        if let prov = raw["translationProvider"]?.stringValue,
           let parsed = TranslationBackend(rawValue: prov) {
            translationBackend = parsed
        }
        if let grid = raw["iosUseGridLayout"]?.boolValue {
            useGridLayout = grid
        }
    }

    func saveSettings() {
        guard !dataDir.isEmpty else { return }
        InterfaceLanguageStore.shared.language = interfaceLanguage

        var raw: [String: JSONValue] = [:]
        if case .loaded(let existing) = JSONStore.load([String: JSONValue].self, from: settingsURL, quarantineCorrupt: false) {
            raw = existing
        }
        raw["language"] = .string(interfaceLanguage.settingValue)
        raw["metadataPreferredLanguage"] = .string(metadataPreferredLanguage.rawValue)
        raw["metadataFallbackLanguage"] = .string(metadataFallbackLanguage.rawValue)
        raw["translationEndpoint"] = .string(translationEndpoint)
        raw["translationModel"] = .string(translationModel)
        raw["translationTargetLanguage"] = .string(translationTargetLanguage)
        raw["translationProvider"] = .string(translationBackend.rawValue)
        raw["iosUseGridLayout"] = .bool(useGridLayout)

        if let err = JSONStore.save(raw, to: settingsURL) {
            errorBanner = err
        }
    }

    var translationAPIKey: String {
        get { IOSKeychain.read(account: "translation-api-key") }
        set { IOSKeychain.write(newValue, account: "translation-api-key") }
    }

    func checkForUpdates() {
        guard !isCheckingUpdate else { return }
        isCheckingUpdate = true
        appUpdateError = nil
        let current = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev"
        Task {
            do {
                let status = try await AppUpdateChecker.checkLatest(currentVersion: current, platform: .iOS)
                appUpdateStatus = status
            } catch {
                appUpdateError = error.localizedDescription
            }
            isCheckingUpdate = false
        }
    }
}
