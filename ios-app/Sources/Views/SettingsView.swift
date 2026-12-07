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
