import SwiftUI
import TsumigeyaCore
import UIKit

struct SettingsView: View {
    @Bindable var store: IOSAppStore
    @State private var apiKeyDraft = ""
    @State private var keySavedHint = false
    @State private var showLanTransfer = false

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

                    if store.translationBackend == .ai {
                        Menu(L("快捷填充常用服务商 / 本地模型…")) {
                            ForEach(TranslationProviderPreset.all) { preset in
                                Button(preset.name) {
                                    store.translationEndpoint = preset.endpoint
                                    store.translationModel = preset.defaultModel
                                }
                            }
                        }
                    }

                    labeledField(L("接口地址")) {
                        TextField("https://api.openai.com/v1/chat/completions", text: $store.translationEndpoint)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                    }

                    labeledField(L("模型名称")) {
                        TextField("gpt-4o-mini", text: $store.translationModel)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }

                    labeledField(L("目标语言")) {
                        TextField(L("简体中文"), text: $store.translationTargetLanguage)
                    }

                    labeledField(L("API Key（存于系统钥匙串）")) {
                        SecureField("sk-...", text: $apiKeyDraft)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }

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

                Section(L("双端互通")) {
                    Button {
                        showLanTransfer = true
                    } label: {
                        Label(L("局域网互传（Mac ↔ iOS）"), systemImage: "wifi")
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
                    storagePathRow(
                        title: L("游戏目录（可通过「文件」App 访问）"),
                        path: GameImportService.gamesRootDirectory.path
                    )
                    storagePathRow(
                        title: L("数据目录"),
                        path: store.dataDir
                    )
                }
            }
            .navigationTitle(L("设置"))
            .sheet(isPresented: $showLanTransfer) {
                LanTransferSheet(store: store)
            }
            .onAppear {
                apiKeyDraft = store.translationAPIKey
            }
        }
    }

    private func labeledField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            content()
        }
        .padding(.vertical, 2)
    }

    private func storagePathRow(title: String, path: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                Text(path)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 4)
            Button {
                UIPasteboard.general.string = path
                store.statusBanner = L("路径已复制到剪贴板。")
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.subheadline)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(L("复制路径"))
        }
        .padding(.vertical, 2)
    }
}
