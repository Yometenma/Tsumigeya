// 设置分组必须覆盖每个键且不重复；默认值兼容已有设置。
import Foundation
import Testing

@testable import TsumigeyaCore

// MARK: - 分组完整性

@Suite("设置分组完整性")
struct SettingsGroupsIntegrityTests {

    /// 每个设置项都恰好被某个分组列一次。
    /// 搬家时漏一项时用户找不到那个开关，而且没有任何东西会报错。
    @Test("没有漏掉的设置项")
    func noMissing() {
        let missing = SettingsGroups.missingSettings()
        #expect(missing.isEmpty, "这些设置项没有被任何分组列：\(missing.map(\.rawValue))")
    }

    /// 也没有重复列出的（重复比漏掉更隐蔽）。
    @Test("没有重复的设置项")
    func noDuplicates() {
        let dup = SettingsGroups.duplicatedSettings()
        #expect(dup.isEmpty, "这些设置项被多个分组重复列：\(dup.map(\.rawValue))")
    }

    /// 分组数量与 id 都对（通用 / 作品信息 / 数据与版本）。
    @Test("3 个分组，作品信息与通用开关清晰分离")
    func groupCount() {
        #expect(SettingsGroups.groups.count == 3)
        #expect(Set(SettingsGroups.groups.map(\.id)).count == 3, "id 不能重复")
    }

    @Test("作品信息设置集中归组，与游戏翻译及版本偏好独立")
    func metadataSettings() {
        let keys = Set(SettingsGroups.group(.metadata)?.keys ?? [])
        #expect(keys.isSuperset(of: [.metadataPreferredLanguage, .metadataFallbackLanguage, .metadataEndpoint, .metadataModel, .metadataMode, .metadataLANEndpoint, .metadataSearchProvider, .metadataSearchEndpoint, .metadataSearchLANEndpoint, .metadataTimeout, .metadataInputLimit, .metadataJSONOutput, .metadataDisableThinking]))
        #expect(SettingsDefaults.string(.metadataSearchProvider, from: [:]) == "native")
        #expect(!SettingsDefaults.boolean(.metadataJSONOutput, from: [:]))
        #expect(SettingsDefaults.string(.metadataSearchResultsPath, from: ["metadataSearchResultsPath": .string("")]) == "")
        #expect(SettingsDefaults.string(.metadataPreferredLanguage, from: [:]) == "zh_CN")
        #expect(SettingsDefaults.string(.metadataFallbackLanguage, from: [:]) == "ja_JP")
    }

    /// 每个分组都有标题与说明（否则界面上是个没名字的盒子）。
    @Test("每个分组都有标题与说明")
    func groupsHaveTitles() {
        for group in SettingsGroups.groups {
            #expect(!group.id.title.isEmpty)
            #expect(!group.id.footnote.isEmpty)
        }
    }
}

// MARK: - 分组的语义归类

@Suite("分组归类")
struct SettingsGroupSemanticsTests {

    /// 通用组整合外观、游戏库、语言与启动开关，同时确保已摘除的旧开关不再出现。
    @Test("通用组完整包含外观、游戏库、语言与启动开关")
    func generalGroup() {
        let keys = SettingsGroups.group(.general)?.keys ?? []
        #expect(keys == [
            .appearance,
            .deletionConfirmation,
            .language,
            .preferredLanguage,
            .fallbackLanguage,
            .languageSwitchPrompt,
            .nonInstalledAutodetect,
            .diagnoseBeforeLaunch,
        ])
        #expect(SettingsGroups.Key(rawValue: "checkModuleUpdatesOnStartup") == nil)
        #expect(SettingsGroups.Key(rawValue: "listView") == nil)
        #expect(SettingsGroups.Key(rawValue: "saveSyncMode") == nil)
    }

    /// `data` 组没有设置项，只放只读信息。这是刻意的空，不是漏项；`missingSettings()` 不应要求它有成员。
    @Test("data 组只放只读信息")
    func dataGroupIsInfoOnly() {
        #expect(SettingsGroups.group(.data)?.keys.isEmpty == true)
        // 但它必须存在（否则用户找不到数据目录在哪）
        #expect(SettingsGroups.group(.data) != nil)
    }
}

// MARK: - 默认值

@Suite("设置默认值")
struct SettingsDefaultsTests {

    /// 所有布尔项只有一个默认值来源：`booleans` 表。
    /// 曾有第二套「缺省当开」的机制（`defaultOn`），两套并存时「用户没设过」随时可能被读成开或关；
    /// 那套机制的唯一消费者是已摘除的多语言偏好开关。
    @Test("没有第二套布尔默认值机制")
    func singleBooleanDefaultSource() {
        // 未在表里的键一律当关，不会被某个隐藏清单抬成开
        for key in SettingsGroups.Key.allCases where SettingsDefaults.booleans[key] == nil {
            let empty: [String: JSONValue] = [:]
            #expect(SettingsDefaults.boolean(key, from: empty) == false,
                    "\(key.rawValue) 不在 booleans 里，缺省应当当关")
        }
    }

    /// 缺省当关：读不出来 / 存的不是布尔 → false；显式 true/false 听用户的。
    @Test("布尔项读不出值时当关")
    func booleanDefaultsToOff() {
        let empty: [String: JSONValue] = [:]
        #expect(SettingsDefaults.boolean(.diagnoseBeforeLaunch, from: empty) == false)

        // 读不出类型时也当关，不能因为值坏了就打开功能。
        let garbage: [String: JSONValue] = ["diagnoseBeforeLaunch": .string("x")]
        #expect(SettingsDefaults.boolean(.diagnoseBeforeLaunch, from: garbage) == false)

        // 用户显式打开过就听他的
        let on: [String: JSONValue] = ["diagnoseBeforeLaunch": .bool(true)]
        #expect(SettingsDefaults.boolean(.diagnoseBeforeLaunch, from: on) == true)
    }

    /// 普通布尔项：缺省按 `booleans` 表。
    @Test("普通布尔项默认值")
    func regularBooleanDefaults() {
        let empty: [String: JSONValue] = [:]
        #expect(SettingsDefaults.boolean(.deletionConfirmation, from: empty) == true)
        #expect(SettingsDefaults.boolean(.nonInstalledAutodetect, from: empty) == true)

        // 显式设了就听用户的
        let off: [String: JSONValue] = ["deletionConfirmation": .bool(false)]
        #expect(SettingsDefaults.boolean(.deletionConfirmation, from: off) == false)
    }

    /// 字符串默认值。
    @Test("字符串默认值")
    func stringDefaults() {
        let empty: [String: JSONValue] = [:]
        #expect(SettingsDefaults.string(.appearance, from: empty) == "system")
        // 界面语言默认跟随系统（用户可改成 zh-CN / en / ja）
        #expect(SettingsDefaults.string(.language, from: empty) == "system")
    }

    /// 空字符串不能当有效值（会回落到默认）。
    @Test("空字符串回落默认值")
    func emptyStringFallsBack() {
        let blank: [String: JSONValue] = ["appearance": .string("")]
        #expect(SettingsDefaults.string(.appearance, from: blank) == "system")
    }
}
