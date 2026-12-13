import Foundation
import Testing
@testable import TsumigeyaCore

@Suite("OCROverlayFilter")
struct OCROverlayFilterTests {

    @Test("CJK 换行自然拼接与英文保留空格")
    func normalizerMergesCJKAndKeepsEnglishSpaces() {
        #expect(OCRTextNormalizer.normalize(["おはよう", "ございます！"]) == "おはようございます！")
        #expect(OCRTextNormalizer.normalize(["Hello", "world!"]) == "Hello world!")
        #expect(OCRTextNormalizer.normalize(["一行目", "二行目"], mergeCJKLines: false) == "一行目\n二行目")
    }

    @Test("打字机逐字显示防抖与重复文本过滤")
    func stabilizerDebouncesTypewriterAndDeduplicates() {
        var stabilizer = OCRStabilizer(stableFramesRequired: 2)

        // 打字机逐步出现，尚未稳定不应触发翻译
        #expect(stabilizer.ingest(["こん"]) == nil)
        #expect(stabilizer.ingest(["こんにちは"]) == nil)
        #expect(stabilizer.ingest(["こんにちは、勇者様！"]) == nil)

        // 连续两帧稳定后触发一次翻译
        #expect(stabilizer.ingest(["こんにちは、勇者様！"]) == "こんにちは、勇者様！")

        // 相同或极高相似度帧不重复触发
        #expect(stabilizer.ingest(["こんにちは、勇者様！"]) == nil)
        #expect(stabilizer.ingest(["こんにちは、勇者様"]) == nil)

        // 纯符号噪声忽略
        #expect(stabilizer.ingest(["……"]) == nil)

        // 下一句台词出现并稳定后触发
        #expect(stabilizer.ingest(["冒険を始めましょう。"]) == nil)
        #expect(stabilizer.ingest(["冒険を始めましょう。"]) == "冒険を始めましょう。")
    }

    @Test("历史记录倒序保留且受容量上限约束")
    func historyRespectsOrderAndCapacity() {
        var stabilizer = OCRStabilizer(maxHistoryCount: 2)
        stabilizer.recordTranslation(source: "A", translation: "甲")
        stabilizer.recordTranslation(source: "B", translation: "乙")
        stabilizer.recordTranslation(source: "C", translation: "丙")

        #expect(stabilizer.history.map(\.source) == ["C", "B"])
        #expect(stabilizer.history.map(\.translation) == ["丙", "乙"])

        stabilizer.clearHistory()
        #expect(stabilizer.history.isEmpty)
    }
}
