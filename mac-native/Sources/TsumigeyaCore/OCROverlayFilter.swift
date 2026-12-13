// 本地 OCR 悬浮翻译的文本归一化、防抖稳定与去重历史（借鉴 LunaTranslator 的去抖与去重管线）。
// 纯 Swift 实现并留在 TsumigeyaCore，便于无图形环境单测与跨模块复用。
import Foundation

public struct OCRHistoryItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let source: String
    public let translation: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), source: String, translation: String) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.translation = translation
    }
}

public enum OCRTextNormalizer {
    /// 将多行 OCR 识别片段拼接为自然语句：中日韩字符换行直接连接，英文词间保留空格。
    public static func normalize(_ lines: [String], mergeCJKLines: Bool = true) -> String {
        let cleaned = lines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return "" }
        guard mergeCJKLines else {
            return cleaned.joined(separator: "\n")
        }

        var result = cleaned[0]
        for next in cleaned.dropFirst() {
            if let lastScalar = result.unicodeScalars.last,
               let firstScalar = next.unicodeScalars.first,
               isCJKOrKana(lastScalar) || isCJKOrKana(firstScalar) {
                result += next
            } else {
                result += " " + next
            }
        }
        return result
    }

    /// 字符二元组 Dice 相似度（0.0–1.0），对日语/中文 OCR 偶发单字抖动鲁棒。
    public static func similarity(_ a: String, _ b: String) -> Double {
        let lhs = stripWhitespace(a)
        let rhs = stripWhitespace(b)
        if lhs == rhs { return lhs.isEmpty ? 0.0 : 1.0 }
        let aChars = Array(lhs)
        let bChars = Array(rhs)
        if aChars.isEmpty || bChars.isEmpty { return 0.0 }
        if aChars.count == 1 || bChars.count == 1 {
            return aChars == bChars ? 1.0 : 0.0
        }

        var counts: [String: Int] = [:]
        counts.reserveCapacity(aChars.count)
        for i in 0..<(aChars.count - 1) {
            let gram = String([aChars[i], aChars[i + 1]])
            counts[gram, default: 0] += 1
        }
        var overlap = 0
        for i in 0..<(bChars.count - 1) {
            let gram = String([bChars[i], bChars[i + 1]])
            if let c = counts[gram], c > 0 {
                overlap += 1
                counts[gram] = c - 1
            }
        }
        let total = (aChars.count - 1) + (bChars.count - 1)
        return total > 0 ? (2.0 * Double(overlap) / Double(total)) : 0.0
    }

    private static func stripWhitespace(_ text: String) -> String {
        String(text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) })
    }

    private static func isCJKOrKana(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3000...0x30FF, // 日文标点、平假名、片假名
             0x3400...0x4DBF, // CJK 扩展 A
             0x4E00...0x9FFF, // CJK 统一表意文字
             0xFF01...0xFF60: // 全角标点与字符
            return true
        default:
            return false
        }
    }
}

/// 防止打字机逐字显示与画面抖动造成重复翻译的状态机。
public struct OCRStabilizer: Sendable, Equatable {
    public var stableFramesRequired: Int
    public var stabilityThreshold: Double
    public var duplicateThreshold: Double
    public var maxHistoryCount: Int

    public private(set) var lastEmitted: String = ""
    public private(set) var pendingText: String = ""
    public private(set) var stableCount: Int = 0
    public private(set) var history: [OCRHistoryItem] = []

    public init(
        stableFramesRequired: Int = 2,
        stabilityThreshold: Double = 0.92,
        duplicateThreshold: Double = 0.90,
        maxHistoryCount: Int = 100
    ) {
        self.stableFramesRequired = max(1, stableFramesRequired)
        self.stabilityThreshold = stabilityThreshold
        self.duplicateThreshold = duplicateThreshold
        self.maxHistoryCount = max(1, maxHistoryCount)
    }

    /// 喂入一帧 OCR 行结果；只有文本稳定且与上次译文原文明显不同时才返回待翻译文本。
    public mutating func ingest(_ rawLines: [String], mergeCJKLines: Bool = true) -> String? {
        let candidate = OCRTextNormalizer.normalize(rawLines, mergeCJKLines: mergeCJKLines)
        guard !candidate.isEmpty, !TranslationTokens.shouldSkipTranslation(candidate) else {
            pendingText = ""
            stableCount = 0
            return nil
        }

        if !lastEmitted.isEmpty,
           OCRTextNormalizer.similarity(candidate, lastEmitted) >= duplicateThreshold {
            pendingText = ""
            stableCount = 0
            return nil
        }

        if stableFramesRequired <= 1 {
            lastEmitted = candidate
            pendingText = ""
            stableCount = 0
            return candidate
        }

        if !pendingText.isEmpty,
           OCRTextNormalizer.similarity(candidate, pendingText) >= stabilityThreshold {
            stableCount += 1
            // 优先保留较长一帧，避免打字机尾字被裁掉。
            if candidate.count >= pendingText.count {
                pendingText = candidate
            }
            if stableCount >= stableFramesRequired {
                let emit = pendingText
                lastEmitted = emit
                pendingText = ""
                stableCount = 0
                return emit
            }
            return nil
        }

        pendingText = candidate
        stableCount = 1
        return nil
    }

    /// 强制单次识别模式：跳过多帧防抖，直接去重后返回文本。
    public mutating func ingestImmediate(_ rawLines: [String], mergeCJKLines: Bool = true) -> String? {
        let candidate = OCRTextNormalizer.normalize(rawLines, mergeCJKLines: mergeCJKLines)
        guard !candidate.isEmpty, !TranslationTokens.shouldSkipTranslation(candidate) else {
            return nil
        }
        lastEmitted = candidate
        pendingText = ""
        stableCount = 0
        return candidate
    }

    public mutating func recordTranslation(source: String, translation: String, at date: Date = Date()) {
        let item = OCRHistoryItem(timestamp: date, source: source, translation: translation)
        history.insert(item, at: 0)
        if history.count > maxHistoryCount {
            history.removeLast(history.count - maxHistoryCount)
        }
    }

    public mutating func resetDeduplication() {
        lastEmitted = ""
        pendingText = ""
        stableCount = 0
    }

    public mutating func clearHistory() {
        history.removeAll()
    }
}
