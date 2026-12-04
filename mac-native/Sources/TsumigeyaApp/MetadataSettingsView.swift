// 作品信息设置页：面向普通玩家优先呈现「资料语言」，将面向非 DLsite 外部站点的
// AI 模型与独立搜索收拢为渐进式展开卡片，局域网 HTTP 授权仅在确实填写局域网地址时按需出现。
import Security
import SwiftUI
import TsumigeyaCore

@MainActor
enum MetadataCredential {
    private static func query(_ endpoint: String, search: Bool) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: search ? "Tsumigeya.Metadata.Search" : "Tsumigeya.Metadata", kSecAttrAccount as String: endpoint]
    }

    static func read(endpoint: String, search: Bool = false) throws -> String {
        guard !endpoint.isEmpty else { return "" }
        var q = query(endpoint, search: search)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw MetadataFailure(L("无法读取作品信息密钥，请检查钥匙串权限。"))
        }
        return value
    }

    static func save(_ value: String, endpoint: String, search: Bool = false) throws {
        guard !endpoint.isEmpty else { throw MetadataFailure(L("请先填写接口地址。")) }
        let q = query(endpoint, search: search)
        if value.isEmpty {
            let status = SecItemDelete(q as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw MetadataFailure(L("无法删除作品信息密钥。")) }
            return
        }
        let attrs = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var item = q
            item.merge(attrs) { _, new in new }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw MetadataFailure(L("无法把作品信息密钥保存到钥匙串。")) }
    }
}

struct MetadataCredentialView: View {
    @Environment(AppStore.self) private var store: AppStore
    var search = false
    @State private var key = ""
    @State private var message = ""
    @State private var isTesting = false
    @State private var testStatus: (ok: Bool, text: String)?
    @State private var testTask: Task<Void, Never>?

    private var endpoint: String {
        search ? store.metadataSearchSettings.effectiveEndpoint : store.metadataAPISettings.endpoint
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsFieldBlock(
                label: search ? L("独立搜索密钥（不与模型共用）") : L("作品信息接口密钥（本机服务可留空）"),
                hint: search
                    ? L("仅保存在系统钥匙串并通过请求头发送；不会上传游戏或存档。")
                    : L("密钥仅保存在系统钥匙串；仅在你主动整理资料时发送网页正文，不会上传游戏或存档。")
            ) {
                SecureField("", text: $key)
                    .formFieldStyle()
            }

            HStack(spacing: 10) {
                Button {
                    do {
                        try MetadataCredential.save(key, endpoint: endpoint, search: search)
                        message = L("密钥已保存在系统钥匙串。")
                    } catch {
                        message = error.localizedDescription
                    }
                } label: {
                    Text(L("保存密钥"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.tsumigeyaPrimaryLabel)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 6)
                        .background(Color.tsumigeyaPrimaryFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)

                Button(isTesting ? L("正在测试…") : L("测试连接")) {
                    runConnectionTest()
                }
                .buttonStyle(.bordered)
                .disabled(isTesting || endpoint.isEmpty)

                if isTesting {
                    ProgressView().controlSize(.small)
                }
            }

            if !message.isEmpty {
                Label(message, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if let testStatus {
                Label(testStatus.text, systemImage: testStatus.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(testStatus.ok ? .green : .orange)
                    .textSelection(.enabled)
            }
        }
        .onAppear(perform: load)
        .onChange(of: endpoint) { _, _ in load() }
        .onDisappear { testTask?.cancel(); testTask = nil; isTesting = false }
    }

    private func load() {
        testTask?.cancel()
        testTask = nil
        isTesting = false
        testStatus = nil
        do {
            key = try MetadataCredential.read(endpoint: endpoint, search: search)
            message = ""
        } catch {
            key = ""
            message = error.localizedDescription
        }
    }

    private func runConnectionTest() {
        testTask?.cancel()
        isTesting = true
        testStatus = nil
        let currentKey = key
        let isSearch = search
        let apiSettings = store.metadataAPISettings
        let searchSettings = store.metadataSearchSettings
        let preferredLang = MetadataLanguage(rawValue: store.settingString(.metadataPreferredLanguage)) ?? .simplifiedChinese
        testTask = Task {
            do {
                if isSearch {
                    let result = try await MetadataSearchService(settings: searchSettings, key: currentKey)
                        .testConnection(language: preferredLang)
                    guard !Task.isCancelled else { return }
                    testStatus = (true, String(format: L("连接成功（%lld ms，返回 %lld 条结果）"), Int64(result.latencyMs), Int64(result.resultCount)))
                } else {
                    let ms = try await MetadataAIService(settings: apiSettings, key: currentKey).testConnection()
                    guard !Task.isCancelled else { return }
                    testStatus = (true, String(format: L("连接成功（%lld ms）"), Int64(ms)))
                }
            } catch {
                guard !Task.isCancelled else { return }
                testStatus = (false, error.localizedDescription)
            }
            isTesting = false
        }
    }
}

struct MetadataLANPermissionView: View {
    @Environment(AppStore.self) private var store: AppStore
    let search: Bool
    @State private var confirming = false
    @State private var requestedEndpoint = ""

    private var endpoint: String {
        search ? store.metadataSearchSettings.effectiveEndpoint : store.metadataAPISettings.endpoint
    }

    private var grantKey: SettingsGroups.Key {
        search ? .metadataSearchLANEndpoint : .metadataLANEndpoint
    }

    private var enabled: Bool {
        !endpoint.isEmpty && store.settingString(grantKey) == endpoint
    }

    /// 仅当用户输入了局域网明文 HTTP 地址或已开启授权时才展示，避免常态下以禁用开关与长警告干扰普通用户。
    private var needsDisplay: Bool {
        if enabled { return true }
        guard URL(string: endpoint)?.scheme == "http" else { return false }
        return MetadataEndpoint.url(endpoint) == nil
            && MetadataEndpoint.url(endpoint, authorizedLANEndpoint: endpoint) != nil
    }

    var body: some View {
        if needsDisplay {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(search ? L("授权当前局域网搜索接口") : L("授权当前局域网模型接口"))
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(L("检测到局域网 HTTP 地址；仅在可信内网中使用，修改地址后授权自动撤销。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { enabled },
                        set: { value in
                            if value {
                                requestedEndpoint = endpoint
                                confirming = true
                            } else {
                                store.setSetting(grantKey, .string(""))
                            }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.orange.opacity(0.24)))
            .alert(L("授权当前局域网接口？"), isPresented: $confirming) {
                Button(L("取消"), role: .cancel) {}
                Button(L("授权此地址")) {
                    guard endpoint == requestedEndpoint else { return }
                    store.setSetting(grantKey, .string(requestedEndpoint))
                }
            } message: {
                Text(L("只连接你信任的服务：\n") + requestedEndpoint + L("\n不会开放端口或修改防火墙。更推荐使用 HTTPS 或安全隧道。"))
            }
        }
    }
}

struct MetadataSearchParametersEditor: View {
    @Environment(AppStore.self) private var store: AppStore
    @State private var draft = "{}"
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsFieldBlock(
                label: L("自定义搜索附加参数（JSON）"),
                hint: L("只填非敏感参数，认证请用上方密钥框；修改后点击按钮保存。")
            ) {
                TextField("", text: $draft)
                    .formFieldStyle()
                    .font(.system(size: 12, design: .monospaced))
            }

            HStack(spacing: 10) {
                Button(L("保存非敏感参数")) {
                    guard draft.utf8.count <= 8000,
                          let object = try? JSONDecoder().decode(JSONValue.self, from: Data(draft.utf8)).objectValue,
                          !MetadataSearchService.containsSecret(object) else {
                        error = L("请输入不含密钥或令牌的 JSON 对象；未保存。")
                        return
                    }
                    store.setSetting(.metadataSearchParameters, .string(draft))
                    error = ""
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(draft == store.settingString(.metadataSearchParameters))

                if !error.isEmpty {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
            }
        }
        .onAppear { draft = store.settingString(.metadataSearchParameters) }
    }
}

struct MetadataSettingsForm: View {
    @Environment(AppStore.self) private var store: AppStore

    @State private var showModelConfig = false
    @State private var showModelAdvanced = false
    @State private var showCustomSearchMapping = false

    private let languages: [SettingsGroups.Key] = [.metadataPreferredLanguage, .metadataFallbackLanguage]
    private let model: [SettingsGroups.Key] = [.metadataEndpoint, .metadataLANEndpoint, .metadataModel, .metadataMode]
    private let options: [SettingsGroups.Key] = [.metadataTimeout, .metadataInputLimit, .metadataJSONOutput, .metadataDisableThinking]
    private let search: [SettingsGroups.Key] = [.metadataSearchEndpoint, .metadataSearchLANEndpoint, .metadataSearchLimit]
    private let custom: [SettingsGroups.Key] = [.metadataSearchMethod, .metadataSearchQueryKey, .metadataSearchResultsPath, .metadataSearchTitlePath, .metadataSearchURLPath, .metadataSearchSummaryPath, .metadataSearchParameters]

    private var isModelConfigured: Bool {
        !store.settingString(.metadataEndpoint).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !store.settingString(.metadataModel).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var searchProvider: String {
        store.settingString(.metadataSearchProvider)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsCard(
                title: L("资料语言"),
                subtitle: L("抓取 DLsite 与外部页面作品资料时的优先显示语言"),
                icon: "doc.text.magnifyingglass"
            ) {
                ForEach(Array(languages.enumerated()), id: \.element) { idx, key in
                    if idx > 0 { Divider().padding(.vertical, 10) }
                    SettingRow(key: key)
                }
            }

            modelSectionCard
            searchSectionCard
        }
    }

    // MARK: - AI 资料整理模型（渐进式展开）

    private var modelSectionCard: some View {
        SettingsCard(
            title: L("整理资料的模型"),
            subtitle: L("可选功能：用于整理非 DLsite 站点的作品简介与标签；仅使用 DLsite 官方资料可不配置。"),
            icon: "sparkles"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(isModelConfigured ? Color.green : Color.tsumigeyaCaution)
                        .frame(width: 7, height: 7)
                    if isModelConfigured {
                        Text(String(format: L("已配置：%@"), store.settingString(.metadataModel)))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(L("尚未配置 AI 整理模型"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button(showModelConfig ? L("收起配置") : (isModelConfigured ? L("修改配置") : L("配置模型"))) {
                        withAnimation(.easeInOut(duration: 0.16)) { showModelConfig.toggle() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

                if showModelConfig {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(model, id: \.self) { key in
                            SettingRow(key: key)
                        }

                        Divider().padding(.vertical, 2)

                        MetadataCredentialView()

                        DisclosureGroup(
                            isExpanded: $showModelAdvanced,
                            content: {
                                VStack(alignment: .leading, spacing: 0) {
                                    ForEach(Array(options.enumerated()), id: \.element) { idx, key in
                                        if idx > 0 { Divider().padding(.vertical, 8) }
                                        SettingRow(key: key)
                                    }
                                }
                                .padding(.top, 10)
                            },
                            label: {
                                Text(L("本地模型与兼容选项"))
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.secondary)
                            }
                        )
                        .padding(12)
                        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
                    }
                    .padding(14)
                    .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
                }
            }
        }
    }

    // MARK: - 联网搜索来源

    private var searchSectionCard: some View {
        SettingsCard(
            title: L("搜索来源"),
            subtitle: L("按作品名查找非 DLsite 作品资料时的联网搜索方式"),
            icon: "magnifyingglass"
        ) {
            VStack(alignment: .leading, spacing: 12) {
                SettingRow(key: .metadataSearchProvider)

                if !["disabled", "native"].contains(searchProvider) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(search, id: \.self) { key in
                            SettingRow(key: key)
                        }

                        if searchProvider == "custom" {
                            DisclosureGroup(
                                isExpanded: $showCustomSearchMapping,
                                content: {
                                    VStack(alignment: .leading, spacing: 10) {
                                        ForEach(custom, id: \.self) { key in
                                            SettingRow(key: key)
                                        }
                                    }
                                    .padding(.top, 10)
                                },
                                label: {
                                    Text(L("自定义搜索请求与字段映射"))
                                        .font(.callout.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                            )
                            .padding(12)
                            .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
                        }

                        Divider().padding(.vertical, 2)

                        MetadataCredentialView(search: true)
                    }
                    .padding(14)
                    .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
                }
            }
        }
    }
}
