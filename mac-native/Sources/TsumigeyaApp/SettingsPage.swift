// 设置页。分组定义在 `SettingsGroups.swift`（纯数据 + 「没漏项」判据），本文件只按分组渲染，
// 不判断某项该属于哪组 —— 那个判断写进 UI 就没人知道全不全。
// 分组切换用分段控件选中一组，`Form` + `Section` 负责分组外观与「标签左、控件右」的表单布局。
import SwiftUI
import TsumigeyaCore

struct SettingsPage: View {
    @Environment(AppStore.self) private var store: AppStore
    @State private var selectedGroup: SettingsGroups.GroupId

    init(initialGroup: SettingsGroups.GroupId = .general) {
        _selectedGroup = State(initialValue: initialGroup)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("设置")).font(.system(size: 24, weight: .bold))
                Text(selectedGroup == .metadata ? L("语言与接口选项自动保存；密钥和自定义参数需单独确认。") : L("更改后自动保存，无需另外确认。"))
                    .font(.callout).foregroundStyle(.secondary)
                Picker(L("设置分组"), selection: $selectedGroup) {
                    ForEach(SettingsGroups.groups, id: \.id) { group in
                        Text(group.id.title).tag(group.id)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.top, 12)
            }
            .padding(24)

            Form {
                ForEach(SettingsGroups.groups.filter { $0.id == selectedGroup }, id: \.id) { group in
                    if group.id == .metadata {
                        MetadataSettingsForm()
                    } else if group.id == .general {
                        Section(L("外观与游戏库")) {
                            SettingRow(key: .appearance)
                            SettingRow(key: .deletionConfirmation)
                        }
                        Section(L("语言与多语言版本")) {
                            SettingRow(key: .language)
                            SettingRow(key: .preferredLanguage)
                            SettingRow(key: .fallbackLanguage)
                            SettingRow(key: .languageSwitchPrompt)
                        }
                        Section(L("启动与引擎")) {
                            SettingRow(key: .nonInstalledAutodetect)
                            SettingRow(key: .diagnoseBeforeLaunch)
                        }
                        GlobalTranslationServiceSection()
                    } else {
                        Section {
                            if group.keys.isEmpty {
                                InfoRows()
                            } else {
                                ForEach(group.keys, id: \.self) { key in
                                    SettingRow(key: key)
                                }
                            }
                        } header: {
                            GroupLabel(id: group.id)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .id(selectedGroup)
        }
        .frame(maxWidth: 900, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - 全局游戏翻译服务设置（与翻译页共用 translation-service.json 与系统钥匙串）

private struct GlobalTranslationServiceSection: View {
    @Environment(AppStore.self) private var store: AppStore
    @State private var settings = TranslationServiceSettings()
    @State private var key = ""
    @State private var message = ""
    @State private var isTesting = false
    @State private var testStatus: (ok: Bool, text: String)?
    @State private var testTask: Task<Void, Never>?

    var body: some View {
        Section {
            formRow(L("翻译接口完整地址")) {
                TextField("", text: $settings.endpoint)
                    .formFieldStyle()
                    .onChange(of: settings.endpoint) { _, newEndpoint in
                        testStatus = nil
                        key = (try? TranslationCredential.read(account: newEndpoint)) ?? ""
                    }
            }
            formRow(L("模型名称")) {
                TextField("", text: $settings.model)
                    .formFieldStyle()
            }
            formRow(L("目标语言")) {
                TextField("", text: $settings.targetLanguage)
                    .formFieldStyle()
            }
            formRow(L("接口密钥（本机免密服务可留空）")) {
                SecureField("", text: $key)
                    .formFieldStyle()
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Button(L("保存接口与密钥")) {
                        do {
                            try TranslationServiceStore.save(settings, key: key, dataDir: store.dataDir)
                            message = L("翻译接口已保存；密钥只存放在系统钥匙串。")
                            for session in store.assistanceSessions.values where !session.busy {
                                session.reload()
                            }
                        } catch {
                            message = error.localizedDescription
                        }
                    }
                    Button(isTesting ? L("正在测试…") : L("测试连接")) {
                        runTest()
                    }
                    .disabled(isTesting || settings.endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if isTesting {
                        ProgressView().controlSize(.small)
                    }
                }
                if !message.isEmpty {
                    Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if let testStatus {
                    Label(testStatus.text, systemImage: testStatus.ok ? "checkmark.circle.fill" : "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(testStatus.ok ? .green : .orange)
                        .textSelection(.enabled)
                }
                Text(L("接口设置供所有游戏的内置翻译共用；远程服务必须使用 HTTPS，本机服务允许 HTTP。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(L("游戏翻译服务"))
        }
        .task(id: store.dataDir) {
            load()
        }
        .onDisappear {
            testTask?.cancel()
            testTask = nil
            isTesting = false
        }
    }

    private func load() {
        testTask?.cancel()
        testTask = nil
        isTesting = false
        testStatus = nil
        message = ""
        if let loaded = try? TranslationServiceStore.load(dataDir: store.dataDir) {
            settings = loaded.settings
            key = loaded.key
        }
    }

    private func runTest() {
        testTask?.cancel()
        isTesting = true
        testStatus = nil
        let currentSettings = settings
        let currentKey = key
        testTask = Task {
            do {
                let ms = try await TranslationService(settings: currentSettings, key: currentKey).testConnection()
                guard !Task.isCancelled else { return }
                testStatus = (true, String(format: L("连接成功（%lld ms）"), Int64(ms)))
            } catch {
                guard !Task.isCancelled else { return }
                testStatus = (false, error.localizedDescription)
            }
            isTesting = false
        }
    }
}

// MARK: - 分组标题

struct GroupLabel: View {
    let id: SettingsGroups.GroupId

    var body: some View {
        HStack(spacing: 6) {
            Text(id.title)
                .font(.system(size: 12, weight: .semibold))
            Text(id.footnote)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - 一行设置

struct SettingRow: View {
    let key: SettingsGroups.Key
    @Environment(AppStore.self) private var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            switch key {
            case .metadataPreferredLanguage, .metadataFallbackLanguage:
                Picker(key == .metadataPreferredLanguage ? L("作品信息优先语言") : L("缺失时回退语言"), selection: Binding(
                    get: { store.settingString(key) }, set: { store.setSetting(key, .string($0)) }
                )) {
                    if key == .metadataFallbackLanguage { Text(L("不回退")).tag("none") }
                    ForEach(MetadataLanguage.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
                }
                Text(L("只选择商品页面语言，不代表游戏支持该语言；未翻译的字段可能保留原文。已有资料请手动刷新。"))
                    .font(.caption).foregroundStyle(.secondary)
            case .metadataEndpoint, .metadataModel:
                formRow(key == .metadataEndpoint ? L("AI 接口完整地址") : L("模型名称")) {
                    TextField("", text: Binding(
                        get: { store.settingString(key) }, set: { store.setSetting(key, .string($0)) }
                    ))
                    .formFieldStyle()
                }
            case .metadataMode:
                Picker(L("AI 接口协议"), selection: Binding(get: { store.settingString(key) }, set: { store.setSetting(key, .string($0)) })) {
                    Text(L("兼容聊天接口 · 可配独立搜索")).tag("chat")
                    Text(L("Responses · 支持原生或独立搜索")).tag("responses")
                }
            case .metadataLANEndpoint, .metadataSearchLANEndpoint:
                MetadataLANPermissionView(search: key == .metadataSearchLANEndpoint)
            case .metadataTimeout, .metadataInputLimit, .metadataSearchLimit:
                Picker(key == .metadataTimeout ? L("模型等待上限") : key == .metadataInputLimit ? L("单次正文长度上限") : L("搜索候选数量上限"), selection: Binding(get: { store.settingString(key) }, set: { store.setSetting(key, .string($0)) })) {
                    if key == .metadataTimeout {
                        Text(L("九十秒")).tag("90"); Text(L("三分钟")).tag("180"); Text(L("五分钟")).tag("300"); Text(L("十分钟")).tag("600")
                    } else if key == .metadataInputLimit {
                        Text(L("八千字")).tag("8000"); Text(L("一万六千字")).tag("16000"); Text(L("三万字")).tag("30000"); Text(L("四万五千字")).tag("45000")
                    } else {
                        Text(L("三条")).tag("3"); Text(L("五条")).tag("5"); Text(L("十条")).tag("10")
                    }
                }
            case .metadataJSONOutput:
                Toggle(L("请求模型输出 JSON 对象"), isOn: boolBinding(key))
                Text(L("仅在服务支持结构化输出时启用；不支持时请关闭，不会自动重试产生额外调用。")) .font(.caption).foregroundStyle(.secondary)
            case .metadataDisableThinking:
                Toggle(L("关闭兼容模型的思考模式"), isOn: boolBinding(key))
                Text(L("仅聊天协议发送模板参数；需服务支持 enable_thinking。默认不发送，避免与其他服务不兼容。")) .font(.caption).foregroundStyle(.secondary)
            case .metadataSearchProvider:
                Picker(L("按名称搜索的方式"), selection: stringBinding(key)) {
                    Text(L("关闭联网搜索")).tag("disabled"); Text(L("模型原生联网")).tag("native")
                    Text(L("独立搜索 · Tavily")).tag("tavily"); Text(L("独立搜索 · SearXNG")).tag("searxng"); Text(L("独立搜索 · 自定义接口")).tag("custom")
                }
                Text(L("独立搜索不要求模型支持联网或工具调用。先搜索并选来源，再由模型读取正文整理。搜索失败不切换其他收费服务。")) .font(.caption).foregroundStyle(.secondary)
            case .metadataSearchEndpoint:
                if !["disabled", "native"].contains(store.settingString(.metadataSearchProvider)) {
                    formRow(L("搜索接口完整地址（Tavily 留空使用官方地址）")) {
                        TextField("", text: stringBinding(key))
                            .formFieldStyle()
                    }
                    Text(L("SearXNG 请填完整搜索路径并在服务端启用 JSON；自定义接口仅支持 JSON 响应和 Bearer 认证。")) .font(.caption).foregroundStyle(.secondary)
                }
            case .metadataSearchMethod:
                if store.settingString(.metadataSearchProvider) == "custom" {
                    Picker(L("自定义搜索请求方式"), selection: stringBinding(key)) { Text(L("GET · 查询参数")).tag("GET"); Text(L("POST · JSON 正文")).tag("POST") }
                }
            case .metadataSearchParameters:
                if store.settingString(.metadataSearchProvider) == "custom" { MetadataSearchParametersEditor() }
            case .metadataSearchQueryKey, .metadataSearchResultsPath, .metadataSearchTitlePath, .metadataSearchURLPath, .metadataSearchSummaryPath:
                if store.settingString(.metadataSearchProvider) == "custom" {
                    formRow(searchFieldLabel) {
                        TextField("", text: stringBinding(key))
                            .formFieldStyle()
                    }
                    if key == .metadataSearchResultsPath { Text(L("字段路径使用点号分隔，结果路径留空表示根数组。")) .font(.caption).foregroundStyle(.secondary) }
                }
            case .appearance:
                Picker(L("外观"), selection: Binding(
                    get: { store.settingString(.appearance) },
                    set: { store.setSetting(.appearance, .string($0)) }
                )) {
                    Text(L("跟随系统")).tag("system")
                    Text(L("浅色")).tag("light")
                    Text(L("深色")).tag("dark")
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 260)

            case .language:
                Picker(L("界面语言"), selection: Binding(
                    get: { store.interfaceLanguage.settingValue },
                    set: { store.setInterfaceLanguage(InterfaceLanguage.fromSetting($0)) }
                )) {
                    Text(L("跟随系统")).tag(InterfaceLanguage.system.settingValue)
                    Text(L("简体中文")).tag(InterfaceLanguage.simplifiedChinese.settingValue)
                    // 语言名用各自的语言写，不走译文表：谁选它，谁就看懂。
                    Text("English").tag(InterfaceLanguage.english.settingValue)
                    Text("日本語").tag(InterfaceLanguage.japanese.settingValue)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 420)
                Text(L("默认跟随系统语言；系统语言不是中文、英文或日文时显示英文。切换后界面立即更新。"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)

            case .preferredLanguage:
                Picker(L("首选语言版本"), selection: stringBinding(key)) {
                    Text(L("不启用")).tag("none")
                    Text(L("中文")).tag("zh")
                    Text(L("日文")).tag("ja")
                    Text(L("英文")).tag("en")
                    Text(L("韩文")).tag("ko")
                }
                Text(L("按目录名后缀（如 _CHN／_EN）识别同一作品的其它语言版本；认不出的目录不提示。"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)

            case .fallbackLanguage:
                Picker(L("次选语言版本"), selection: stringBinding(key)) {
                    Text(L("不启用")).tag("none")
                    Text(L("中文")).tag("zh")
                    Text(L("日文")).tag("ja")
                    Text(L("英文")).tag("en")
                    Text(L("韩文")).tag("ko")
                }

            case .languageSwitchPrompt:
                Toggle(L("启动非偏好语言版时提示"), isOn: boolBinding(key))
                Text(L("在游戏详情页提示这一版不是首选或次选语言，并列出同作品的其它版本。"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)

            case .deletionConfirmation:
                Toggle(L("删除游戏前弹确认"), isOn: Binding(
                    get: { store.settingBool(.deletionConfirmation) },
                    set: { store.setSetting(.deletionConfirmation, .bool($0)) }
                ))

            case .nonInstalledAutodetect:
                Toggle(L("自动识别未装引擎的游戏"), isOn: Binding(
                    get: { store.settingBool(.nonInstalledAutodetect) },
                    set: { store.setSetting(.nonInstalledAutodetect, .bool($0)) }
                ))
                Text(L("关掉后批量入库只收录运行时已就绪的游戏；扫描会说明跳过了多少个。单个添加不受影响。"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)

            case .diagnoseBeforeLaunch:
                Toggle(L("启动前自动诊断"), isOn: Binding(
                    get: { store.settingBool(.diagnoseBeforeLaunch) },
                    set: { store.setSetting(.diagnoseBeforeLaunch, .bool($0)) }
                ))
                Text(L("诊断是纯本地文件扫描，毫秒级。只在发现阻断问题（运行时缺失、目录不可读等）时拦下启动并说明原因。"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        }

    private func stringBinding(_ key: SettingsGroups.Key) -> Binding<String> {
        Binding(get: { store.settingString(key) }, set: { store.setSetting(key, .string($0)) })
    }
    private func boolBinding(_ key: SettingsGroups.Key) -> Binding<Bool> {
        Binding(get: { store.settingBool(key) }, set: { store.setSetting(key, .bool($0)) })
    }
    private var searchFieldLabel: String {
        switch key {
        case .metadataSearchQueryKey: L("关键词参数名")
        case .metadataSearchResultsPath: L("结果数组路径")
        case .metadataSearchTitlePath: L("结果标题路径")
        case .metadataSearchURLPath: L("结果链接路径")
        case .metadataSearchSummaryPath: L("结果摘要路径")
        default: L("附加参数（JSON，不含密钥）")
        }
    }
}

struct InfoRows: View {
    @Environment(AppStore.self) private var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            InfoRow(L("数据目录"), store.dataDir, mono: true)
            Button(L("在访达中打开数据目录")) {
                NSWorkspace.shared.open(URL(fileURLWithPath: store.dataDir))
            }
            InfoRow(L("版本"), appVersion)
            InfoRow(L("平台"), "macOS \(platformString)")
        }
    }

    /// 安装包使用 Info.plist；SwiftPM 开发入口没有版本信息，回退成开发标记。
    /// 回退值不能写具体版本号：写死过 `3.1.0` 而发版早已走远，开发构建显示的版本会和真实发版对不上。
    /// 这里不是界面文案，别走 `L()`：版本号不该按界面语言变。
    private var appVersion: String {
        if let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
           !v.isEmpty {
            return v
        }
        return "dev"
    }

    private var platformString: String {
        "\(ProcessInfo.processInfo.operatingSystemVersion.majorVersion)"
            + ".\(ProcessInfo.processInfo.operatingSystemVersion.minorVersion) · "
            + (Arch.current() == .arm64 ? "arm64" : "x64")
    }
}

struct InfoRow: View {
    let label: String
    let value: String
    var mono: Bool = false

    init(_ label: String, _ value: String, mono: Bool = false) {
        self.label = label
        self.value = value
        self.mono = mono
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 120, alignment: .leading)
            Text(value)
                .font(mono ? .system(size: 11, design: .monospaced) : .system(size: 12))
                .textSelection(.enabled)
                .lineLimit(2)
                .truncationMode(.middle)
            Spacer()
        }
    }
}
