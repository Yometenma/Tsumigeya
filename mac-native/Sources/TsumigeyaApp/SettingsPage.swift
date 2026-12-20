// 设置页：对齐主界面、翻译与修改器窗口的卡片式视觉与渐进式披露风格。
// 分组定义仍在 `SettingsGroups.swift`（纯数据 + 完整性测试），本文件负责分层卡片渲染。
import AppKit
import SwiftUI
import TsumigeyaCore

struct SettingsPage: View {
    var sidebarVisible: Bool = true
    var onToggleSidebar: (() -> Void)? = nil

    @Environment(AppStore.self) private var store: AppStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedGroup: SettingsGroups.GroupId
    @State private var showLanTransfer = false

    init(
        initialGroup: SettingsGroups.GroupId = .general,
        sidebarVisible: Bool = true,
        onToggleSidebar: (() -> Void)? = nil
    ) {
        _selectedGroup = State(initialValue: initialGroup)
        self.sidebarVisible = sidebarVisible
        self.onToggleSidebar = onToggleSidebar
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topBar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch selectedGroup {
                    case .general:
                        generalContent
                    case .metadata:
                        MetadataSettingsForm()
                    case .data:
                        InfoRows()
                    }
                }
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
            .scrollIndicators(.automatic)
            .id(selectedGroup)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.tsumigeyaCanvas)
    }

    // MARK: - 吸顶顶栏与胶囊分组切换

    private var topBar: some View {
        HStack(spacing: 12) {
            if !sidebarVisible, let onToggleSidebar {
                Button(action: onToggleSidebar) {
                    Image(systemName: "sidebar.leading")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help(L("展开侧边栏（⌘⌥S）"))
                .accessibilityLabel(L("展开侧边栏"))
            }

            Text(L("设置"))
                .font(.system(size: 16, weight: .bold))

            Spacer(minLength: 12)

            HStack(spacing: 2) {
                ForEach(SettingsGroups.groups, id: \.id) { group in
                    let selected = selectedGroup == group.id
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            selectedGroup = group.id
                        }
                    } label: {
                        Text(group.id.title)
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(selected ? .primary : .secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(colorScheme == .dark ? Color(white: 0.20) : Color.white)
                                        .shadow(
                                            color: .black.opacity(colorScheme == .dark ? 0.25 : 0.08),
                                            radius: colorScheme == .dark ? 2 : 3,
                                            y: 1
                                        )
                                }
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(3)
            .background(
                colorScheme == .dark ? Color(white: 0.12) : Color.black.opacity(0.055),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.tsumigeyaBorder, lineWidth: 0.75)
            )
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(Color.tsumigeyaTopBar)
    }

    // MARK: - 「通用」页签内容

    private var generalContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsCard(
                title: L("外观与游戏库"),
                subtitle: L("界面主题、显示语言与防误删保护"),
                icon: "paintbrush"
            ) {
                SettingRow(key: .appearance)
                Divider().padding(.vertical, 10)
                SettingRow(key: .language)
                Divider().padding(.vertical, 10)
                SettingRow(key: .deletionConfirmation)
            }

            SettingsCard(
                title: L("多语言游戏版本"),
                subtitle: L("当同一作品包含多个语言目录（如 _CHN／_EN）时的自动识别偏好"),
                icon: "globe"
            ) {
                SettingRow(key: .preferredLanguage)
                Divider().padding(.vertical, 10)
                SettingRow(key: .fallbackLanguage)
                Divider().padding(.vertical, 10)
                SettingRow(key: .languageSwitchPrompt)
            }

            SettingsCard(
                title: L("启动与引擎"),
                subtitle: L("批量入库识别、启动前检查与 Wine 后端偏好"),
                icon: "play.circle"
            ) {
                SettingRow(key: .nonInstalledAutodetect)
                Divider().padding(.vertical, 10)
                SettingRow(key: .diagnoseBeforeLaunch)
                Divider().padding(.vertical, 10)
                SettingRow(key: .wineDefaultBackend)
                Divider().padding(.vertical, 10)
                SettingRow(key: .wineCustomPath)
            }

            GlobalTranslationServiceSection()

            SettingsCard(
                title: L("局域网互传（Mac ↔ iOS）"),
                subtitle: L("在同一 Wi-Fi 下向 iPhone / iPad 推送兼容游戏或双向同步存档"),
                icon: "wifi"
            ) {
                HStack {
                    Text(L("通过 6 位配对码建立本机局域网直连，不经过任何第三方服务器。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L("打开局域网互传…")) {
                        showLanTransfer = true
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .sheet(isPresented: $showLanTransfer) {
            LanTransferSheet()
                .environment(store)
        }
        .task {
            store.refreshWineExternalBackends()
        }
    }
}

// MARK: - 通用卡片与设置行基础组件（与 MetadataSettingsView 共享）

struct SettingsCard<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var icon: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 0) {
                content()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }
}

struct SettingsControlRow<Control: View>: View {
    let title: String
    var subtitle: String? = nil
    var stacked: Bool = false
    @ViewBuilder var control: () -> Control

    var body: some View {
        if stacked {
            VStack(alignment: .leading, spacing: 8) {
                labelBlock
                control()
            }
            .padding(.vertical, 2)
        } else {
            HStack(alignment: .center, spacing: 16) {
                labelBlock
                Spacer(minLength: 12)
                control()
            }
            .padding(.vertical, 2)
        }
    }

    private var labelBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsFieldBlock<Field: View>: View {
    let label: String
    var hint: String? = nil
    @ViewBuilder var field: () -> Field

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
            field()
            if let hint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - 全局游戏翻译服务（状态条 + 按需展开配置）

private struct GlobalTranslationServiceSection: View {
    @Environment(AppStore.self) private var store: AppStore
    @State private var settings = TranslationServiceSettings()
    @State private var key = ""
    @State private var message = ""
    @State private var isExpanded = false
    @State private var isTesting = false
    @State private var testStatus: (ok: Bool, text: String)?
    @State private var testTask: Task<Void, Never>?

    private var isConfigured: Bool {
        settings.isReadyForBackend
    }

    var body: some View {
        SettingsCard(
            title: L("游戏翻译服务"),
            subtitle: L("支持 AI 大模型、Apple 系统离线机翻、DeepL/DeepLX 与 Google 免费机翻；也可直接导入现成译文。"),
            icon: "character.bubble"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(isConfigured ? Color.green : Color.tsumigeyaCaution)
                        .frame(width: 7, height: 7)
                    if isConfigured {
                        Text(String(format: L("已就绪：%@ → %@"), settings.backend == .ai ? settings.model : settings.backend.title, settings.targetLanguage))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(L("尚未配置翻译接口（也可切换免密机翻）"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button(isExpanded ? L("收起配置") : (isConfigured ? L("修改接口") : L("配置接口"))) {
                        withAnimation(.easeInOut(duration: 0.16)) { isExpanded.toggle() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

                if isExpanded {
                    TranslationServiceConfigView(
                        settings: $settings,
                        key: $key,
                        showBackendPicker: true,
                        isTesting: isTesting,
                        testStatus: testStatus,
                        statusMessage: message,
                        onEndpointChanged: {
                            testStatus = nil
                            key = (try? TranslationCredential.read(account: settings.endpoint)) ?? ""
                        },
                        onApplyPreset: { preset in
                            settings.endpoint = preset.endpoint
                            settings.model = preset.defaultModel
                            settings.concurrency = preset.recommendedConcurrency
                            settings.batchSize = preset.recommendedBatchSize
                            testStatus = nil
                            key = (try? TranslationCredential.read(account: preset.endpoint)) ?? ""
                        },
                        onSave: {
                            do {
                                try TranslationServiceStore.save(settings, key: key, dataDir: store.dataDir)
                                message = L("翻译接口已保存；密钥只存放在系统钥匙串。")
                                for session in store.assistanceSessions.values where !session.busy {
                                    session.reload()
                                }
                            } catch {
                                message = error.localizedDescription
                            }
                        },
                        onTest: { runTest() }
                    )
                }
            }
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

// MARK: - 一行设置（卡片样式）

struct SettingRow: View {
    let key: SettingsGroups.Key
    @Environment(AppStore.self) private var store: AppStore

    var body: some View {
        switch key {
        case .metadataPreferredLanguage:
            SettingsControlRow(
                title: L("作品信息优先语言"),
                subtitle: L("抓取资料时优先使用的语言（不影响游戏内语言）")
            ) {
                Picker("", selection: stringBinding(key)) {
                    ForEach(MetadataLanguage.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
                }
                .labelsHidden()
                .frame(width: 170)
            }

        case .metadataFallbackLanguage:
            SettingsControlRow(
                title: L("缺失时回退语言"),
                subtitle: L("优先语言缺失时的备用语言")
            ) {
                Picker("", selection: stringBinding(key)) {
                    Text(L("不回退")).tag("none")
                    ForEach(MetadataLanguage.allCases, id: \.rawValue) { Text($0.name).tag($0.rawValue) }
                }
                .labelsHidden()
                .frame(width: 170)
            }

        case .metadataEndpoint:
            SettingsFieldBlock(label: L("AI 接口完整地址")) {
                TextField("https://api.openai.com/v1/chat/completions", text: stringBinding(key))
                    .formFieldStyle()
            }

        case .metadataModel:
            SettingsFieldBlock(label: L("模型名称")) {
                TextField("gpt-4o-mini", text: stringBinding(key))
                    .formFieldStyle()
            }

        case .metadataMode:
            SettingsControlRow(
                title: L("AI 接口协议"),
                subtitle: L("绝大多数兼容 OpenAI 的服务选「聊天接口」；需模型原生联网时选 Responses。")
            ) {
                Picker("", selection: stringBinding(key)) {
                    Text(L("兼容聊天接口 · 可配独立搜索")).tag("chat")
                    Text(L("Responses · 支持原生或独立搜索")).tag("responses")
                }
                .labelsHidden()
                .frame(width: 240)
            }

        case .metadataLANEndpoint, .metadataSearchLANEndpoint:
            MetadataLANPermissionView(search: key == .metadataSearchLANEndpoint)

        case .metadataTimeout:
            SettingsControlRow(title: L("模型等待上限")) {
                Picker("", selection: stringBinding(key)) {
                    Text(L("九十秒")).tag("90")
                    Text(L("三分钟")).tag("180")
                    Text(L("五分钟")).tag("300")
                    Text(L("十分钟")).tag("600")
                }
                .labelsHidden()
                .frame(width: 140)
            }

        case .metadataInputLimit:
            SettingsControlRow(title: L("单次正文长度上限")) {
                Picker("", selection: stringBinding(key)) {
                    Text(L("八千字")).tag("8000")
                    Text(L("一万六千字")).tag("16000")
                    Text(L("三万字")).tag("30000")
                    Text(L("四万五千字")).tag("45000")
                }
                .labelsHidden()
                .frame(width: 140)
            }

        case .metadataSearchLimit:
            SettingsControlRow(title: L("搜索候选数量上限")) {
                Picker("", selection: stringBinding(key)) {
                    Text(L("三条")).tag("3")
                    Text(L("五条")).tag("5")
                    Text(L("十条")).tag("10")
                }
                .labelsHidden()
                .frame(width: 140)
            }

        case .metadataJSONOutput:
            SettingsControlRow(
                title: L("请求模型输出 JSON 对象"),
                subtitle: L("仅在接口支持结构化输出时启用；不支持时请关闭。")
            ) {
                Toggle("", isOn: boolBinding(key))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

        case .metadataDisableThinking:
            SettingsControlRow(
                title: L("关闭兼容模型的思考模式"),
                subtitle: L("仅聊天协议发送模板参数，需接口支持 enable_thinking，默认关闭。")
            ) {
                Toggle("", isOn: boolBinding(key))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

        case .metadataSearchProvider:
            SettingsControlRow(
                title: L("按名称搜索的方式"),
                subtitle: L("仅用于「AI／手动」页签的联网搜索")
            ) {
                Picker("", selection: stringBinding(key)) {
                    Text(L("关闭联网搜索")).tag("disabled")
                    Text(L("模型原生联网")).tag("native")
                    Text(L("独立搜索 · Tavily")).tag("tavily")
                    Text(L("独立搜索 · SearXNG")).tag("searxng")
                    Text(L("独立搜索 · 自定义接口")).tag("custom")
                }
                .labelsHidden()
                .frame(width: 210)
            }

        case .metadataSearchEndpoint:
            if !["disabled", "native"].contains(store.settingString(.metadataSearchProvider)) {
                SettingsFieldBlock(
                    label: L("搜索接口完整地址（Tavily 留空使用官方地址）"),
                    hint: L("SearXNG 请填完整搜索路径并开启 JSON；自定义接口仅支持 JSON 响应和 Bearer 认证。")
                ) {
                    TextField("", text: stringBinding(key))
                        .formFieldStyle()
                }
            }

        case .metadataSearchMethod:
            if store.settingString(.metadataSearchProvider) == "custom" {
                SettingsControlRow(title: L("自定义搜索请求方式")) {
                    Picker("", selection: stringBinding(key)) {
                        Text(L("GET · 查询参数")).tag("GET")
                        Text(L("POST · JSON 正文")).tag("POST")
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
            }

        case .metadataSearchParameters:
            if store.settingString(.metadataSearchProvider) == "custom" {
                MetadataSearchParametersEditor()
            }

        case .metadataSearchQueryKey, .metadataSearchResultsPath, .metadataSearchTitlePath, .metadataSearchURLPath, .metadataSearchSummaryPath:
            if store.settingString(.metadataSearchProvider) == "custom" {
                SettingsFieldBlock(
                    label: searchFieldLabel,
                    hint: key == .metadataSearchResultsPath ? L("字段路径使用点号分隔，结果路径留空表示根数组。") : nil
                ) {
                    TextField("", text: stringBinding(key))
                        .formFieldStyle()
                }
            }

        case .appearance:
            SettingsControlRow(title: L("外观")) {
                Picker("", selection: Binding(
                    get: { store.settingString(.appearance) },
                    set: { store.setSetting(.appearance, .string($0)) }
                )) {
                    Text(L("跟随系统")).tag("system")
                    Text(L("浅色")).tag("light")
                    Text(L("深色")).tag("dark")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
            }

        case .language:
            SettingsControlRow(
                title: L("界面语言"),
                stacked: true
            ) {
                Picker("", selection: Binding(
                    get: { store.interfaceLanguage.settingValue },
                    set: { store.setInterfaceLanguage(InterfaceLanguage.fromSetting($0)) }
                )) {
                    Text(L("跟随系统")).tag(InterfaceLanguage.system.settingValue)
                    Text(L("简体中文")).tag(InterfaceLanguage.simplifiedChinese.settingValue)
                    Text("English").tag(InterfaceLanguage.english.settingValue)
                    Text("日本語").tag(InterfaceLanguage.japanese.settingValue)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 360, alignment: .leading)
            }

        case .preferredLanguage:
            SettingsControlRow(title: L("首选语言版本")) {
                Picker("", selection: stringBinding(key)) {
                    Text(L("不启用")).tag("none")
                    Text(L("中文")).tag("zh")
                    Text(L("日文")).tag("ja")
                    Text(L("英文")).tag("en")
                    Text(L("韩文")).tag("ko")
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 140)
            }

        case .fallbackLanguage:
            SettingsControlRow(
                title: L("次选语言版本"),
                subtitle: L("没有首选语言版本时的备选语言。")
            ) {
                Picker("", selection: stringBinding(key)) {
                    Text(L("不启用")).tag("none")
                    Text(L("中文")).tag("zh")
                    Text(L("日文")).tag("ja")
                    Text(L("英文")).tag("en")
                    Text(L("韩文")).tag("ko")
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 140)
            }

        case .languageSwitchPrompt:
            SettingsControlRow(
                title: L("启动非偏好语言版时提示"),
                subtitle: L("在详情页提醒当前不是偏好语言，并提供同作品其它版本快捷切换。")
            ) {
                Toggle("", isOn: boolBinding(key))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

        case .deletionConfirmation:
            SettingsControlRow(
                title: L("删除游戏前弹确认"),
                subtitle: L("仅从列表移除，不删除磁盘文件")
            ) {
                Toggle("", isOn: Binding(
                    get: { store.settingBool(.deletionConfirmation) },
                    set: { store.setSetting(.deletionConfirmation, .bool($0)) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

        case .nonInstalledAutodetect:
            SettingsControlRow(
                title: L("自动识别未装引擎的游戏"),
                subtitle: L("关闭后批量入库将跳过尚未安装引擎的作品；单个添加不受影响。")
            ) {
                Toggle("", isOn: Binding(
                    get: { store.settingBool(.nonInstalledAutodetect) },
                    set: { store.setSetting(.nonInstalledAutodetect, .bool($0)) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

        case .diagnoseBeforeLaunch:
            SettingsControlRow(
                title: L("启动前自动诊断"),
                subtitle: L("启动前快速检查目录与运行组件，遇到缺失或异常时提前拦截并说明原因。")
            ) {
                Toggle("", isOn: Binding(
                    get: { store.settingBool(.diagnoseBeforeLaunch) },
                    set: { store.setSetting(.diagnoseBeforeLaunch, .bool($0)) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

        case .wineDefaultBackend:
            SettingsControlRow(
                title: L("默认 Wine 后端"),
                subtitle: L("所有 Windows 游戏默认使用的运行后端；可在单个游戏的「启动配置」中单独覆盖，不同后端自动隔离容器。")
            ) {
                Picker("", selection: stringBinding(key)) {
                    Text(L("内置 Wine（WineCX + DXMT）")).tag(WineBackendKind.managed.rawValue)
                    if let cx = store.detectedCrossOver {
                        Text(String(format: L("本机 %@（已检测）"), cx.displayName)).tag(WineBackendKind.crossover.rawValue)
                    } else {
                        Text(L("本机 CrossOver（未检测到）")).tag(WineBackendKind.crossover.rawValue)
                    }
                    Text(L("自定义外部 Wine")).tag(WineBackendKind.custom.rawValue)
                }
                .labelsHidden()
                .frame(width: 240)
            }

        case .wineCustomPath:
            SettingsFieldBlock(
                label: L("自定义外部 Wine 路径"),
                hint: customWineValidationHint
            ) {
                HStack(spacing: 8) {
                    TextField(L("例如 /opt/homebrew/bin 或自定义 wine 目录"), text: stringBinding(key))
                        .formFieldStyle()
                        .font(.system(size: 12, design: .monospaced))
                    Button(L("浏览…")) {
                        chooseCustomWinePath()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

        case .metadataExternalConsent:
            SettingsControlRow(
                title: L("记住外部 AI／搜索发送同意"),
                subtitle: L("开启后，在「AI／手动」页联网查找或整理公开网页时不再每次重复勾选确认（可能产生接口费用）。")
            ) {
                Toggle("", isOn: boolBinding(.metadataExternalConsent))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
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

    private var customWineValidationHint: String {
        switch store.customWineValidation {
        case .empty:
            return L("可选：指定包含 wine 与 wineserver 的 bin 目录，供全局默认或单游戏切换使用。")
        case .valid(let binary, _):
            return String(format: L("已验证可用：%@"), (binary as NSString).abbreviatingWithTildeInPath)
        case .missingWine(let expected):
            return String(format: L("未找到 wine 可执行文件：%@"), (expected as NSString).abbreviatingWithTildeInPath)
        case .missingWineserver(let expected):
            return String(format: L("缺少配套 wineserver：%@"), (expected as NSString).abbreviatingWithTildeInPath)
        case .notExecutable(let path):
            return String(format: L("文件没有执行权限：%@"), (path as NSString).abbreviatingWithTildeInPath)
        }
    }

    private func chooseCustomWinePath() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("选择路径")
        panel.message = L("选择自定义 Wine 的 bin 目录或 wine 可执行文件")
        let current = store.settingString(.wineCustomPath)
        if !current.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: (current as NSString).expandingTildeInPath)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.setSetting(.wineCustomPath, .string(url.path))
    }
}

// MARK: - 「数据与版本」页签

struct InfoRows: View {
    @Environment(AppStore.self) private var store: AppStore
    @State private var copiedPath = false
    @State private var copyTask: Task<Void, Never>?

    private var installedEngineCount: Int {
        EngineRegistry.launchable.filter { store.isEngineInstalled($0.folder) }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            appAboutCard
            dataDirectoryCard
        }
        .onDisappear {
            copyTask?.cancel()
            copyTask = nil
        }
    }

    private var appAboutCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                if let icon = NSApp?.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                } else {
                    Image(systemName: "gamecontroller.fill")
                        .font(.system(size: 22))
                        .frame(width: 48, height: 48)
                        .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Tsumigeya")
                            .font(.system(size: 16, weight: .bold))
                        Text(appVersion)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.tsumigeyaSurface, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
                    }
                    Text(L("macOS 同人游戏启动器与本地资料库"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()

                Button {
                    store.checkForUpdates()
                } label: {
                    if store.isCheckingUpdate {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 14, height: 14)
                    } else {
                        Label(L("检查更新"), systemImage: "arrow.triangle.2.circlepath")
                            .font(.system(size: 12, weight: .medium))
                    }
                }
                .buttonStyle(.bordered)
                .disabled(store.isCheckingUpdate)
            }

            if let error = store.appUpdateError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            } else if let status = store.appUpdateStatus {
                HStack(spacing: 10) {
                    switch status {
                    case .upToDate(let current, let latest):
                        let shown = (current.isEmpty || current.lowercased() == "dev") ? latest.version : current
                        Label(String(format: L("已是最新版本（v%@）"), shown), systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    case .updateAvailable(_, let latest):
                        Label(String(format: L("发现新版本 v%@"), latest.version), systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                        Spacer()
                        Button(L("前往下载")) {
                            NSWorkspace.shared.open(latest.assetURL ?? latest.pageURL)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }

            HStack(spacing: 12) {
                statTile(label: L("版本"), value: appVersion)
                statTile(label: L("平台"), value: "macOS \(platformString)")
                statTile(
                    label: L("本地游戏库"),
                    value: String(format: L("%lld 款游戏 · %lld 个引擎"), Int64(store.games.count), Int64(installedEngineCount))
                )
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private var dataDirectoryCard: some View {
        SettingsCard(
            title: L("数据目录"),
            subtitle: L("游戏清单、作品资料、界面偏好与已安装的运行引擎均保存在这里。"),
            icon: "externaldrive"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Text((store.dataDir as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

                HStack(spacing: 10) {
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: store.dataDir))
                    } label: {
                        Label(L("在访达中打开数据目录"), systemImage: "folder")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.tsumigeyaPrimaryLabel)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(Color.tsumigeyaPrimaryFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(store.dataDir, forType: .string)
                        copyTask?.cancel()
                        withAnimation(.easeInOut(duration: 0.14)) { copiedPath = true }
                        copyTask = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(1800))
                            guard !Task.isCancelled else { return }
                            withAnimation(.easeInOut(duration: 0.14)) { copiedPath = false }
                        }
                    } label: {
                        Label(copiedPath ? L("已复制路径") : L("复制路径"), systemImage: copiedPath ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func statTile(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
    }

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
