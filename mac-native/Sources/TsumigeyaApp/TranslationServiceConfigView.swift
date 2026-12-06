// 共享翻译服务配置表单：供「设置 → 通用」与「游戏翻译」独立窗口复用，保持 4 种后端行为完全一致。
import SwiftUI
import TsumigeyaCore

struct TranslationServiceConfigView: View {
    @Binding var settings: TranslationServiceSettings
    @Binding var key: String
    var showBackendPicker: Bool = false
    var isTesting: Bool
    var testStatus: (ok: Bool, text: String)?
    var isFetchingModels: Bool = false
    var availableModels: [String] = []
    var statusMessage: String = ""
    var disabled: Bool = false
    var onEndpointChanged: () -> Void
    var onApplyPreset: (TranslationProviderPreset) -> Void
    var onSave: () -> Void
    var onTest: () -> Void
    var onFetchModels: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showBackendPicker {
                Picker(L("默认翻译引擎"), selection: $settings.backend) {
                    ForEach(TranslationBackend.allCases) { backend in
                        Text(backend.title).tag(backend)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            switch settings.backend {
            case .apple:
                Text(L("使用 macOS 系统内置离线翻译，完全免费、无需密钥和联网；首次使用某语言对时系统会自动提示下载语言包。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    LabeledContent(L("源语言")) {
                        Picker(L("源语言"), selection: $settings.sourceLanguage) {
                            Text(L("日语 (ja)")).tag("ja")
                            Text(L("英语 (en)")).tag("en")
                            Text(L("韩语 (ko)")).tag("ko")
                        }
                        .labelsHidden()
                        .frame(width: 130)
                    }
                    LabeledContent(L("目标语言")) {
                        TextField("", text: $settings.targetLanguage)
                            .formFieldStyle()
                    }
                }
                Button(L("保存设置"), action: onSave)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

            case .google:
                Text(L("免密钥免费在线机翻，适合快速通篇机翻预览；支持多路并发加速。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    LabeledContent(L("源语言")) {
                        Picker(L("源语言"), selection: $settings.sourceLanguage) {
                            Text(L("自动检测")).tag("auto")
                            Text(L("日语 (ja)")).tag("ja")
                            Text(L("英语 (en)")).tag("en")
                            Text(L("韩语 (ko)")).tag("ko")
                        }
                        .labelsHidden()
                        .frame(width: 130)
                    }
                    LabeledContent(L("目标语言")) {
                        TextField("", text: $settings.targetLanguage)
                            .formFieldStyle()
                    }
                }
                Stepper(
                    String(format: L("并发数：%lld"), Int64(settings.clampedConcurrency)),
                    value: $settings.concurrency,
                    in: 1...8
                )
                .font(.caption)
                HStack(spacing: 10) {
                    Button(L("保存设置"), action: onSave)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button(isTesting ? L("正在测试…") : L("测试连接"), action: onTest)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isTesting)
                    if isTesting { ProgressView().controlSize(.small) }
                }

            case .deepl:
                HStack(spacing: 8) {
                    Text(L("快捷预设")).font(.caption).foregroundStyle(.secondary)
                    Menu(L("选择 DeepL 节点…")) {
                        Button("DeepL Free API") {
                            settings.endpoint = "https://api-free.deepl.com/v2/translate"
                            settings.concurrency = 4
                            settings.batchSize = 20
                            onEndpointChanged()
                        }
                        Button("DeepL Pro API") {
                            settings.endpoint = "https://api.deepl.com/v2/translate"
                            settings.concurrency = 6
                            settings.batchSize = 25
                            onEndpointChanged()
                        }
                        Button(L("DeepLX (本机免密)")) {
                            settings.endpoint = "http://127.0.0.1:1188/translate"
                            settings.concurrency = 4
                            settings.batchSize = 10
                            onEndpointChanged()
                        }
                    }
                    .controlSize(.small)
                }
                LabeledContent(L("接口完整地址")) {
                    TextField("https://api-free.deepl.com/v2/translate", text: $settings.endpoint)
                        .formFieldStyle()
                        .onChange(of: settings.endpoint) { _, _ in onEndpointChanged() }
                }
                LabeledContent(L("目标语言")) {
                    TextField("", text: $settings.targetLanguage)
                        .formFieldStyle()
                }
                LabeledContent(L("API 密钥")) {
                    SecureField(L("本机 DeepLX 可留空"), text: $key)
                        .formFieldStyle()
                }
                HStack(spacing: 16) {
                    Stepper(
                        String(format: L("并发数：%lld"), Int64(settings.clampedConcurrency)),
                        value: $settings.concurrency,
                        in: 1...16
                    )
                    .font(.caption)
                    Stepper(
                        String(format: L("每批条数：%lld"), Int64(settings.clampedBatchSize)),
                        value: $settings.batchSize,
                        in: 1...40
                    )
                    .font(.caption)
                }
                HStack(spacing: 10) {
                    Button(L("保存接口与密钥"), action: onSave)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button(isTesting ? L("正在测试…") : L("测试连接"), action: onTest)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isTesting || settings.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if isTesting { ProgressView().controlSize(.small) }
                }

            case .ai:
                HStack(spacing: 8) {
                    Text(L("快捷预设"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Menu(L("选择常用服务商…")) {
                        ForEach(TranslationProviderPreset.all) { preset in
                            Button(preset.name) {
                                onApplyPreset(preset)
                            }
                        }
                    }
                    .controlSize(.small)
                    Spacer()
                    if let onFetchModels {
                        Button(isFetchingModels ? L("获取中…") : L("获取模型列表"), action: onFetchModels)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(isFetchingModels || settings.url == nil)
                    }
                }

                LabeledContent(L("接口完整地址")) {
                    TextField("https://api.deepseek.com/v1/chat/completions", text: $settings.endpoint)
                        .formFieldStyle()
                        .onChange(of: settings.endpoint) { _, _ in onEndpointChanged() }
                }
                LabeledContent(L("模型名称")) {
                    HStack(spacing: 6) {
                        TextField("deepseek-chat", text: $settings.model)
                            .formFieldStyle()
                        if !availableModels.isEmpty {
                            Menu {
                                ForEach(availableModels.prefix(40), id: \.self) { m in
                                    Button(m) { settings.model = m }
                                }
                            } label: {
                                Image(systemName: "chevron.down.circle")
                            }
                            .menuStyle(.borderlessButton)
                            .frame(width: 24)
                        }
                    }
                }
                LabeledContent(L("目标语言")) {
                    TextField("", text: $settings.targetLanguage)
                        .formFieldStyle()
                }
                LabeledContent(L("接口密钥")) {
                    SecureField(L("本机服务可留空"), text: $key)
                        .formFieldStyle()
                }
                HStack(spacing: 16) {
                    Stepper(
                        String(format: L("并发数：%lld"), Int64(settings.clampedConcurrency)),
                        value: $settings.concurrency,
                        in: 1...16
                    )
                    .font(.caption)
                    Stepper(
                        String(format: L("每批条数：%lld"), Int64(settings.clampedBatchSize)),
                        value: $settings.batchSize,
                        in: 1...40
                    )
                    .font(.caption)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("自定义风格提示词（可选，例如指定口吻、人称或专有名词习惯）"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField(L("留空则使用内置日系 RPG / Galgame 本地化规范"), text: $settings.customPrompt)
                        .formFieldStyle()
                }
                HStack(spacing: 10) {
                    Button(L("保存接口与密钥"), action: onSave)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button(isTesting ? L("正在测试…") : L("测试连接"), action: onTest)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isTesting || settings.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if isTesting {
                        ProgressView().controlSize(.small)
                    }
                }
                Text(L("兼容 OpenAI 聊天补全接口，远程需 HTTPS、本机允许 HTTP。密钥仅存系统钥匙串，所有游戏共用。"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if !statusMessage.isEmpty {
                Label(statusMessage, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if let testStatus {
                Label(testStatus.text, systemImage: testStatus.ok ? "checkmark.circle.fill" : "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(testStatus.ok ? .green : .orange)
                    .textSelection(.enabled)
            }
        }
        .padding(12)
        .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
        .disabled(disabled)
    }
}
