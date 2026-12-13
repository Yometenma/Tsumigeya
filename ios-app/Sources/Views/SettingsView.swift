import SwiftUI
import TsumigeyaCore

struct SettingsView: View {
    @Bindable var store: IOSAppStore
    @State private var apiKeyDraft = ""
    @State private var keySavedHint = false

    var body: some View {
        NavigationStack {
            Form {
                Section(L("界面与语言")) {
                    Picker(L("界面语言"), selection: $store.interfaceLanguage) {
                        Text(L("跟随系统")).tag(InterfaceLanguage.system)
                        Text("简体中文").tag(InterfaceLanguage.simplifiedChinese)
                        Text("English").tag(InterfaceLanguage.english)
                        Text("日本語").tag(InterfaceLanguage.japanese)
                    }
                    .onChange(of: store.interfaceLanguage) { _, _ in
                        store.saveSettings()
                    }
                }

                Section(L("元数据抓取偏好")) {
                    Picker(L("首选语言"), selection: $store.metadataPreferredLanguage) {
                        Text("简体中文").tag(MetadataLanguage.simplifiedChinese)
                        Text("繁體中文").tag(MetadataLanguage.traditionalChinese)
                        Text("日本語").tag(MetadataLanguage.japanese)
                        Text("English").tag(MetadataLanguage.english)
                    }
                    Picker(L("回退语言"), selection: $store.metadataFallbackLanguage) {
                        Text("日本語").tag(MetadataLanguage.japanese)
                        Text("简体中文").tag(MetadataLanguage.simplifiedChinese)
                        Text("English").tag(MetadataLanguage.english)
                    }
                }

                Section(L("翻译服务（实时与批量翻译）")) {
                    Picker(L("翻译引擎"), selection: $store.translationBackend) {
                        ForEach(TranslationBackend.allCases, id: \.self) { backend in
                            Text(backend.rawValue.uppercased()).tag(backend)
                        }
                    }

                    TextField(L("接口地址"), text: $store.translationEndpoint)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    TextField(L("模型名称"), text: $store.translationModel)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    TextField(L("目标语言"), text: $store.translationTargetLanguage)

                    SecureField(L("API Key（存于系统钥匙串）"), text: $apiKeyDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button(L("保存翻译与偏好设置")) {
                        store.translationAPIKey = apiKeyDraft
                        store.saveSettings()
                        keySavedHint = true
                    }

                    if keySavedHint {
                        Text(L("设置已保存。"))
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }

                Section(L("版本与更新")) {
                    HStack {
                        Text(L("当前版本"))
                        Spacer()
                        Text((Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev")
                            .foregroundStyle(.secondary)
                            .monospaced()
                    }
                    Button {
                        store.checkForUpdates()
                    } label: {
                        HStack {
                            Text(L("检查更新"))
                            Spacer()
                            if store.isCheckingUpdate {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(store.isCheckingUpdate)

                    if let error = store.appUpdateError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else if let status = store.appUpdateStatus {
                        switch status {
                        case .upToDate(let current, let latest):
                            let shown = (current.isEmpty || current.lowercased() == "dev") ? latest.version : current
                            Label(String(format: L("已是最新版本（v%@）"), shown), systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.green)
                        case .updateAvailable(_, let latest):
                            Link(destination: latest.pageURL) {
                                Label(String(format: L("发现新版本 v%@，点击前往下载"), latest.version), systemImage: "arrow.down.circle.fill")
                                    .font(.caption.weight(.semibold))
                            }
                        }
                    }
                }

                Section(L("存储位置")) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("游戏目录（可通过「文件」App 访问）"))
                            .font(.caption.weight(.medium))
                        Text(GameImportService.gamesRootDirectory.path)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("数据目录"))
                            .font(.caption.weight(.medium))
                        Text(store.dataDir)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(L("设置"))
            .onAppear {
                apiKeyDraft = store.translationAPIKey
            }
        }
    }
}
