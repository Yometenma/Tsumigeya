import Foundation
import Testing
@testable import TsumigeyaApp
@testable import TsumigeyaCore

@Suite("编辑页与作品信息展示")
@MainActor
struct EditFormPresentationTests {

    @Test("左上角按钮按是否有未保存改动切换文案")
    func dismissTitleFollowsDirtyState() {
        #expect(GameEditView.dismissTitle(isDirty: false) == "关闭")
        #expect(GameEditView.dismissTitle(isDirty: true) == "取消")
    }

    @Test("抓取时间按界面 locale 格式化，解析失败回退原字符串")
    func fetchTimeFormattedPerLocale() {
        let raw = "2026-11-30T12:34:56Z"
        let zh = MetadataTimestamp.display(raw, locale: Locale(identifier: "zh-Hans"))
        #expect(!zh.contains("T"))
        #expect(zh.contains("2026"))
        #expect(MetadataTimestamp.display(raw, locale: Locale(identifier: "en")) != raw)
        #expect(!MetadataTimestamp.display("2026-11-30T12:34:56.789Z", locale: Locale(identifier: "en")).contains("T"))
        #expect(MetadataTimestamp.display("2026 年某天", locale: Locale(identifier: "en")) == "2026 年某天")
        #expect(MetadataTimestamp.display("", locale: Locale(identifier: "en")) == "")
    }

    @Test("详情页参数名走翻译层，不直接露英文键名")
    func detailArgsUseTranslatedLabels() {
        let label = EngineArgsLabels.label(
            engine: "mkxpz", key: "rgssVersion", manifestLabel: "RGSS Version")
        #expect(label == "RGSS 版本")
        #expect(label != "rgssVersion")
        #expect(label != "RGSS Version")
    }
}
