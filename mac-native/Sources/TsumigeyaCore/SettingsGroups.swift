// 设置页的分组定义。
// 分组是数据，另有判据核对：`settingsKeys` 里每一项恰好被某个分组列一次。
// 漏项不会编译失败，只会让用户在页面上找不到对应开关，所以必须有测试守着。
import Foundation

public enum SettingsGroups {

    /// 一个设置项的身份（= `Settings` 的字段名）。
    public enum Key: String, CaseIterable, Sendable {
        case appearance
        case language
        case deletionConfirmation
        case nonInstalledAutodetect
        case diagnoseBeforeLaunch
        case preferredLanguage
        case fallbackLanguage
        case languageSwitchPrompt
        case metadataPreferredLanguage, metadataFallbackLanguage, metadataEndpoint, metadataModel, metadataMode
        case metadataLANEndpoint, metadataTimeout, metadataInputLimit, metadataJSONOutput, metadataDisableThinking, metadataSearchProvider, metadataSearchEndpoint, metadataSearchLANEndpoint, metadataSearchLimit, metadataSearchMethod, metadataSearchQueryKey, metadataSearchResultsPath, metadataSearchTitlePath, metadataSearchURLPath, metadataSearchSummaryPath, metadataSearchParameters
    }

    /// 全部设置项的唯一清单。
    ///
    /// 新增设置字段时必须同时加到这里并归入某个分组，否则 `missingSettings()` 的测试会失败；
    /// 漏掉的表现是用户找不到开关，不是编译错。
    ///
    /// 不含只读信息（数据目录 / 版本 / 平台）：它们不是开关，
    /// 由 App 侧 `InfoRows` 直接从 `AppStore` 与 `Bundle` 取值渲染。
    public static var settingsKeys: [Key] { Key.allCases }

    /// 分组 id。
    public enum GroupId: String, CaseIterable, Sendable {
        case appearance
        case library
        case language
        case launch
        case data
        case metadata

        /// 分组标题。中文是源语言，直接写在代码里。
        /// 标题走 `L10n.string` 取译文，`en` / `ja` 放在各自 `.lproj`；
        /// 取不到译文时回落中文，即 key 本身。
        public var title: String {
            switch self {
            case .appearance: return L10n.string("外观")
            case .library: return L10n.string("游戏库")
            case .language: return L10n.string("语言")
            case .launch: return L10n.string("启动与引擎")
            case .data: return L10n.string("数据与版本")
            case .metadata: return L10n.string("作品信息")
            }
        }

        /// 分组说明（一句话讲「这一组管什么」）。
        public var footnote: String {
            switch self {
            case .appearance: return L10n.string("界面看到的样子")
            case .library: return L10n.string("游戏库里的日常行为")
            case .language: return L10n.string("界面语言与多语言版本偏好")
            case .launch: return L10n.string("与「游戏能不能起来」相关的开关")
            case .data: return L10n.string("数据目录与版本信息")
            case .metadata: return L10n.string("刮削语言与独立 AI 接口")
            }
        }
    }

    /// 一个分组。
    public struct Group: Sendable {
        public let id: GroupId
        /// 这一组里有哪些设置项（顺序即页面里的显示顺序）。
        public let keys: [Key]

        public init(id: GroupId, keys: [Key]) {
            self.id = id
            self.keys = keys
        }
    }

    /// 分组定义。
    ///
    /// 按用户「想改什么」归类，不按功能上线顺序。
    /// `diagnoseBeforeLaunch` 与 `nonInstalledAutodetect` 都属 `launch` 组：
    /// 它们都影响这次启动会不会被拦、能不能认出来。
    public static let groups: [Group] = [
        Group(id: .appearance, keys: [.appearance]),
        Group(id: .library,
              keys: [.deletionConfirmation]),
        Group(id: .language,
              keys: [.language, .preferredLanguage, .fallbackLanguage, .languageSwitchPrompt]),
        Group(id: .metadata,
              keys: [.metadataPreferredLanguage, .metadataFallbackLanguage, .metadataEndpoint, .metadataModel, .metadataMode, .metadataLANEndpoint, .metadataTimeout, .metadataInputLimit, .metadataJSONOutput, .metadataDisableThinking, .metadataSearchProvider, .metadataSearchEndpoint, .metadataSearchLANEndpoint, .metadataSearchLimit, .metadataSearchMethod, .metadataSearchQueryKey, .metadataSearchResultsPath, .metadataSearchTitlePath, .metadataSearchURLPath, .metadataSearchSummaryPath, .metadataSearchParameters]),
        Group(id: .launch,
              keys: [.nonInstalledAutodetect, .diagnoseBeforeLaunch]),
        // `data` 组没有设置项，只放只读信息（数据目录 / 版本）；
        // `keys` 为空是刻意的，设置页对空 `keys` 走 `InfoRows()`，否则用户找不到数据目录在哪。
        Group(id: .data, keys: []),
    ]

    /// 被分组漏掉的设置项（应恒为空）。
    /// 漏项不会报错，只会让用户找不到开关，这条判据是本文件的意义所在。
    public static func missingSettings(from groups: [Group] = SettingsGroups.groups) -> [Key] {
        var covered: Set<Key> = []
        for group in groups { covered.formUnion(group.keys) }
        return settingsKeys.filter { !covered.contains($0) }
    }

    /// 被分组重复列出的设置项（应恒为空）。
    /// 重复比漏掉更隐蔽：同一开关出现在两个组里，用户改一处、另一处看似没变，
    /// 会误以为存在两个独立设置。
    public static func duplicatedSettings(from groups: [Group] = SettingsGroups.groups) -> [Key] {
        var counts: [Key: Int] = [:]
        for group in groups {
            for key in group.keys { counts[key, default: 0] += 1 }
        }
        return counts.filter { $0.value > 1 }.map(\.key)
    }

    /// 按 id 找分组。
    public static func group(_ id: GroupId) -> Group? {
        groups.first { $0.id == id }
    }
}

// MARK: - 设置的默认值

/// 设置值的存储形态。
///
/// 用 `[String: JSONValue]` 而不是强类型 struct：设置里的未知键要保留。
public enum SettingsDefaults {

    /// 布尔项的默认值。
    /// 读不到值、或存的不是布尔时用这里的默认值；缺省当关。
    public static let booleans: [SettingsGroups.Key: Bool] = [
        .deletionConfirmation: true,
        .nonInstalledAutodetect: true,
    ]

    /// 读一个布尔设置。
    ///
    /// 判据：显式布尔就听用户的，其余回落 `booleans`（缺省当关）。
    public static func boolean(
        _ key: SettingsGroups.Key, from settings: [String: JSONValue]
    ) -> Bool {
        if let value = settings[key.rawValue] {
            if case .bool(let b) = value { return b }
        }
        return booleans[key] ?? false
    }

    /// 字符串设置的默认值。
    public static let strings: [SettingsGroups.Key: String] = [
        // 外观：system = 跟随系统（默认）
        .appearance: "system",
        // 界面语言：system = 跟随系统（默认）；其余为 zh-CN / en / ja
        .language: "system",
        // 多语言版本偏好：首选中文、次选日文（用户是中文用户、玩日系游戏）。
        // 消费方是 `LanguageVariant` + 详情页提示，不是界面语言。
        .preferredLanguage: "zh",
        .fallbackLanguage: "ja",
        .metadataPreferredLanguage: "zh_CN", .metadataFallbackLanguage: "ja_JP",
        .metadataMode: "chat", .metadataTimeout: "180", .metadataInputLimit: "16000",
        .metadataSearchProvider: "native", .metadataSearchLimit: "5", .metadataSearchMethod: "GET",
        .metadataSearchQueryKey: "q", .metadataSearchResultsPath: "results", .metadataSearchTitlePath: "title",
        .metadataSearchURLPath: "url", .metadataSearchSummaryPath: "content", .metadataSearchParameters: "{}",
    ]

    /// 读一个字符串设置。
    public static func string(
        _ key: SettingsGroups.Key, from settings: [String: JSONValue]
    ) -> String {
        if key == .metadataSearchResultsPath, let value = settings[key.rawValue]?.stringValue { return value }
        if let value = settings[key.rawValue]?.stringValue, !value.isEmpty {
            return value
        }
        return strings[key] ?? ""
    }
}
