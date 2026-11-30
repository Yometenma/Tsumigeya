// 设置分组必须覆盖每个键且不重复；默认值兼容已有设置。
import Foundation
import Testing

@testable import TsumigeyaCore

// MARK: - 分组完整性

@Suite("设置分组完整性")
struct SettingsGroupsIntegrityTests {

    /// ⚠️ **本文件最重要的一条**：每个设置项都恰好被某个分组列一次。
    ///
    /// 守的是：搬家时漏一项 → 用户找不到那个开关，而且**没有任何东西会报错**。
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

    /// 分组数量与 id 都对（含独立作品信息组）。
    @Test("6 个分组，作品信息不混入游戏语言版本偏好")
    func groupCount() {
        #expect(SettingsGroups.groups.count == 6)
        #expect(Set(SettingsGroups.groups.map(\.id)).count == 6, "id 不能重复")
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

    /// 语言组只放当前可用的界面语言。
    ///
    /// ⚠️ 多语言版本偏好（首选／次选语言、非偏好语言版提示）三个键已摘除：
    ///    它们各自有默认值却没有任何消费者，检测逻辑从未实现。
    @Test("语言组")
    func languageGroup() {
        let keys = SettingsGroups.group(.language)?.keys ?? []
        #expect(keys == [.language])
        #expect(SettingsGroups.Key(rawValue: "preferredLanguage") == nil)
        #expect(SettingsGroups.Key(rawValue: "fallbackLanguage") == nil)
        #expect(SettingsGroups.Key(rawValue: "languageSwitchPrompt") == nil)
    }

    /// ⚠️ 两个「影响这次启动」的开关同组。
    ///
    /// ⚠️ 曾经的 `checkModuleUpdatesOnStartup`（启动时检查引擎更新）已摘除：
    ///    整条更新检查链从未实现，它唯一依赖的 `hasUpdate` 在生产代码里零调用。
    ///    不把无效开关显示为可用。
    @Test("启动相关开关同组")
    func launchKeysTogether() {
        let keys = SettingsGroups.group(.launch)?.keys ?? []
        #expect(keys == [.nonInstalledAutodetect, .diagnoseBeforeLaunch])
        #expect(SettingsGroups.Key(rawValue: "checkModuleUpdatesOnStartup") == nil)
    }

    /// ⚠️ **`data` 组没有设置项**（只放只读信息）。
    ///
    /// 这条是**刻意的空**，不是漏项 —— 它解释为什么 `missingSettings()` 里
    /// 不该出现 data 组的成员（它本来就没有）。
    @Test("data 组只放只读信息")
    func dataGroupIsInfoOnly() {
        #expect(SettingsGroups.group(.data)?.keys.isEmpty == true)
        // 但它必须存在（否则用户找不到数据目录在哪）
        #expect(SettingsGroups.group(.data) != nil)
    }

    /// 外观组只提供当前可用的主题设置。
    @Test("外观组")
    func appearanceGroup() {
        let keys = SettingsGroups.group(.appearance)?.keys ?? []
        #expect(keys == [.appearance])
        #expect(SettingsGroups.Key(rawValue: "listView") == nil)
    }

    /// 游戏库组只放当前可用的删确认。
    ///
    /// ⚠️ 存档走游戏详情「存档」页的手动导入导出，本就不需要设置项；
    ///    曾经的 `saveSyncMode` 只存了一个从不被读取的 `none`，已摘除。
    @Test("游戏库组")
    func libraryGroup() {
        let keys = SettingsGroups.group(.library)?.keys ?? []
        #expect(keys == [.deletionConfirmation])
        #expect(SettingsGroups.Key(rawValue: "saveSyncMode") == nil)
    }
}

// MARK: - 默认值

@Suite("设置默认值")
struct SettingsDefaultsTests {

    /// ⚠️ **所有布尔项只有一个默认值来源：`booleans` 表**。
    ///
    /// 守的是：曾经有过第二套「缺省当开」的机制（`defaultOn`），
    /// 两套并存时「用户没设过」随时可能被读成「用户开了」或「用户关了」。
    /// 那套机制的唯一消费者是已摘除的多语言偏好开关，现在不再存在。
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

        // ⚠️ **读不出类型时也当关**（不能因为值坏了就打开功能）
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

    /// 空字符串**不能**当有效值（会回落到默认）。
    @Test("空字符串回落默认值")
    func emptyStringFallsBack() {
        let blank: [String: JSONValue] = ["appearance": .string("")]
        #expect(SettingsDefaults.string(.appearance, from: blank) == "system")
    }
}
