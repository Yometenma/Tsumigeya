import Foundation

public struct GlossaryTerm: Codable, Sendable, Equatable, Identifiable {
    public var source: String
    public var target: String
    public var note: String?
    public var unknownFields: [String: JSONValue] = [:]
    public var id: String { source }
    public init(source: String, target: String, note: String? = nil) {
        self.source = source
        self.target = target
        self.note = note
    }
}

extension GlossaryTerm {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        source = try container.decode(String.self, forKey: AnyCodingKey("source"))
        target = try container.decode(String.self, forKey: AnyCodingKey("target"))
        note = try container.decodeIfPresent(String.self, forKey: AnyCodingKey("note"))
        let known: Set<String> = ["source", "target", "note"]
        for key in container.allKeys where !known.contains(key.stringValue) {
            unknownFields[key.stringValue] = try container.decode(JSONValue.self, forKey: key)
        }
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: AnyCodingKey.self)
        try container.encode(source, forKey: AnyCodingKey("source"))
        try container.encode(target, forKey: AnyCodingKey("target"))
        try container.encodeIfPresent(note, forKey: AnyCodingKey("note"))
        let known: Set<String> = ["source", "target", "note"]
        for (key, value) in unknownFields where !known.contains(key) {
            try container.encode(value, forKey: AnyCodingKey(key))
        }
    }
}

public struct TranslationEntry: Codable, Sendable, Equatable, Identifiable {
    public var source: String
    public var target: String
    public var contexts: [String]
    public var failure: String?
    public var unknownFields: [String: JSONValue] = [:]
    public var id: String { source }
    public init(source: String, target: String = "", contexts: [String] = [], failure: String? = nil) {
        self.source = source; self.target = target; self.contexts = contexts; self.failure = failure
    }
}

public struct TranslationCatalog: Codable, Sendable, Equatable {
    public var identity: String
    public var entries: [TranslationEntry]
    public var glossary: [GlossaryTerm]
    public var unknownFields: [String: JSONValue] = [:]
    public init(identity: String, entries: [TranslationEntry] = [], glossary: [GlossaryTerm] = []) {
        self.identity = identity
        self.entries = entries
        self.glossary = glossary
    }
    public var dictionary: [String: String] {
        Dictionary(entries.filter { !$0.target.isEmpty }.map { ($0.source, $0.target) }, uniquingKeysWith: { _, last in last })
    }
    public var completed: Int { entries.filter { !$0.target.isEmpty }.count }
    public mutating func merge(_ incoming: [TranslationEntry]) {
        var positions = Dictionary(entries.enumerated().map { ($0.element.source, $0.offset) }, uniquingKeysWith: { first, _ in first })
        for entry in incoming {
            if let i = positions[entry.source] {
                entries[i].contexts = Array(Set(entries[i].contexts + entry.contexts)).sorted()
                if !entry.target.isEmpty { entries[i].target = entry.target; entries[i].failure = nil }
            } else { positions[entry.source] = entries.count; entries.append(entry) }
        }
    }
    public mutating func mergeGlossary(_ incoming: [GlossaryTerm]) {
        var positions = Dictionary(glossary.enumerated().map { ($0.element.source, $0.offset) }, uniquingKeysWith: { first, _ in first })
        for term in incoming {
            let src = term.source.trimmingCharacters(in: .whitespacesAndNewlines)
            let dst = term.target.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !src.isEmpty, !dst.isEmpty else { continue }
            if let i = positions[src] {
                glossary[i].target = dst
                if let note = term.note, !note.isEmpty { glossary[i].note = note }
            } else {
                positions[src] = glossary.count
                glossary.append(.init(source: src, target: dst, note: term.note))
            }
        }
    }
    public func matchingGlossary(for texts: [String], limit: Int = 30) -> [GlossaryTerm] {
        guard !glossary.isEmpty, !texts.isEmpty else { return [] }
        let combined = texts.joined(separator: "\n")
        var matched: [GlossaryTerm] = []
        for term in glossary where !term.source.isEmpty && !term.target.isEmpty {
            if combined.contains(term.source) {
                matched.append(term)
                if matched.count >= limit { break }
            }
        }
        return matched
    }
}

extension TranslationEntry {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        source = try container.decode(String.self, forKey: AnyCodingKey("source"))
        target = try container.decode(String.self, forKey: AnyCodingKey("target"))
        contexts = try container.decode([String].self, forKey: AnyCodingKey("contexts"))
        failure = try container.decodeIfPresent(String.self, forKey: AnyCodingKey("failure"))
        let known: Set<String> = ["source", "target", "contexts", "failure"]
        for key in container.allKeys where !known.contains(key.stringValue) {
            unknownFields[key.stringValue] = try container.decode(JSONValue.self, forKey: key)
        }
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: AnyCodingKey.self)
        try container.encode(source, forKey: AnyCodingKey("source"))
        try container.encode(target, forKey: AnyCodingKey("target"))
        try container.encode(contexts, forKey: AnyCodingKey("contexts"))
        try container.encodeIfPresent(failure, forKey: AnyCodingKey("failure"))
        let known: Set<String> = ["source", "target", "contexts", "failure"]
        for (key, value) in unknownFields where !known.contains(key) {
            try container.encode(value, forKey: AnyCodingKey(key))
        }
    }
}

extension TranslationCatalog {
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        identity = try container.decode(String.self, forKey: AnyCodingKey("identity"))
        entries = try container.decode([TranslationEntry].self, forKey: AnyCodingKey("entries"))
        glossary = try container.decodeIfPresent([GlossaryTerm].self, forKey: AnyCodingKey("glossary")) ?? []
        let known: Set<String> = ["identity", "entries", "glossary"]
        for key in container.allKeys where !known.contains(key.stringValue) {
            unknownFields[key.stringValue] = try container.decode(JSONValue.self, forKey: key)
        }
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: AnyCodingKey.self)
        try container.encode(identity, forKey: AnyCodingKey("identity"))
        try container.encode(entries, forKey: AnyCodingKey("entries"))
        if !glossary.isEmpty {
            try container.encode(glossary, forKey: AnyCodingKey("glossary"))
        }
        let known: Set<String> = ["identity", "entries", "glossary"]
        for (key, value) in unknownFields where !known.contains(key) {
            try container.encode(value, forKey: AnyCodingKey(key))
        }
    }
}

public struct TranslationImportReport: Sendable, Equatable {
    public var entries: [TranslationEntry]
    public var skippedEmpty: Int
    public var skippedInvalid: Int
}

public enum TranslationFiles {
    public static func url(project: AssistanceProject, dataDir: String) -> URL {
        URL(fileURLWithPath: dataDir).appendingPathComponent("translations/\(project.identity).json")
    }
    public static func load(project: AssistanceProject, dataDir: String) throws -> TranslationCatalog {
        let url = url(project: project, dataDir: dataDir)
        guard FileManager.default.fileExists(atPath: url.path) else { return .init(identity: project.identity) }
        let catalog = try JSONDecoder().decode(TranslationCatalog.self, from: Data(contentsOf: url))
        guard catalog.identity == project.identity, Set(catalog.entries.map(\.source)).count == catalog.entries.count else {
            throw AssistanceError.invalid(L10n.string("译文目录的游戏身份或条目不正确，原件已保留。"))
        }
        return catalog
    }
    public static func save(_ catalog: TranslationCatalog, project: AssistanceProject, dataDir: String) throws {
        guard Set(catalog.entries.map(\.source)).count == catalog.entries.count,
              catalog.entries.allSatisfy({ !$0.source.isEmpty }),
              catalog.identity == project.identity, try AssistanceProject.detect(folder: project.root.path) == project else { throw AssistanceError.invalid(L10n.string("译文目录与游戏不匹配，或游戏数据库已改变。")) }
        for entry in catalog.entries where !entry.target.isEmpty { try TranslationTokens.validate(source: entry.source, target: entry.target) }
        let url = url(project: project, dataDir: dataDir)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: url.path) { _ = try load(project: project, dataDir: dataDir) }
        if let error = JSONStore.save(catalog, to: url) { throw AssistanceError.invalid(String(format: L10n.string("译文保存失败：%@"), "\(error)")) }
    }
    /// 宽松导入现成译文文件：支持 MTool（ManualTransFile.json）、ParaTranz JSON 数组、CSV/TSV。
    /// 自动跳过空译文、MTool 元信息键与个别坏控制符条目，不因单条问题整份拒收。
    public static func importedLenient(_ data: Data, fileExtension: String = "json") throws -> TranslationImportReport {
        guard data.count <= 64 * 1024 * 1024 else { throw AssistanceError.invalid(L10n.string("译文文件超过 64 MB。")) }
        let ext = fileExtension.lowercased()
        let pairs: [(String, String)]
        if ext == "csv" || ext == "tsv" {
            guard let text = String(data: data, encoding: .utf8) else {
                throw AssistanceError.invalid(L10n.string("译文文件不是有效的 UTF-8 文本。"))
            }
            pairs = parseDelimited(text, delimiter: ext == "tsv" ? "\t" : ",")
        } else if let dict = try? JSONDecoder().decode([String: String].self, from: data) {
            pairs = dict.sorted(by: { $0.key < $1.key }).map { ($0.key, $0.value) }
        } else if let array = try? JSONDecoder().decode([[String: JSONValue]].self, from: data) {
            pairs = array.compactMap { row -> (String, String)? in
                let src = row["original"]?.stringValue ?? row["source"]?.stringValue ?? row["key"]?.stringValue
                let dst = row["translation"]?.stringValue ?? row["target"]?.stringValue ?? row["value"]?.stringValue ?? ""
                guard let src, !src.isEmpty else { return nil }
                return (src, dst)
            }
        } else {
            throw AssistanceError.invalid(L10n.string("无法识别的译文格式，请使用 MTool JSON、ParaTranz JSON 或 CSV/TSV。"))
        }
        guard !pairs.isEmpty else { throw AssistanceError.invalid(L10n.string("译文文件没有条目。")) }
        var entries: [TranslationEntry] = []
        var skippedEmpty = 0
        var skippedInvalid = 0
        for (source, target) in pairs {
            if source.isEmpty || source.hasPrefix("__MTool") || source.hasPrefix("_mtool") { continue }
            if target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                skippedEmpty += 1
                continue
            }
            do {
                try TranslationTokens.validate(source: source, target: target)
                entries.append(.init(source: source, target: target, contexts: ["导入"]))
            } catch {
                skippedInvalid += 1
            }
        }
        guard !entries.isEmpty else {
            throw AssistanceError.invalid(L10n.string("译文文件中没有可导入的有效条目。"))
        }
        return .init(entries: entries, skippedEmpty: skippedEmpty, skippedInvalid: skippedInvalid)
    }

    private static func parseDelimited(_ text: String, delimiter: Character) -> [(String, String)] {
        let cleaned = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        var rows: [[String]] = []
        var currentRow: [String] = []
        var field = ""
        var inQuotes = false
        let chars = Array(cleaned)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.append("\""); i += 2; continue }
                    inQuotes = false
                } else {
                    field.append(c)
                }
            } else if c == "\"" && field.isEmpty {
                inQuotes = true
            } else if c == delimiter {
                currentRow.append(field); field = ""
            } else if c == "\r" || c == "\n" {
                if c == "\r" && i + 1 < chars.count && chars[i + 1] == "\n" { i += 1 }
                currentRow.append(field); field = ""
                if !currentRow.allSatisfy({ $0.isEmpty }) { rows.append(currentRow) }
                currentRow = []
            } else {
                field.append(c)
            }
            i += 1
        }
        if !field.isEmpty || !currentRow.isEmpty {
            currentRow.append(field)
            if !currentRow.allSatisfy({ $0.isEmpty }) { rows.append(currentRow) }
        }
        guard !rows.isEmpty else { return [] }
        var srcIdx = 0, dstIdx = 1, startRow = 0
        let header = rows[0].map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let srcNames: Set<String> = ["source", "original", "key", "orig", "jp", "原文"]
        let dstNames: Set<String> = ["target", "translation", "translated", "value", "zh", "cn", "译文"]
        if let s = header.firstIndex(where: { srcNames.contains($0) }),
           let d = header.firstIndex(where: { dstNames.contains($0) }), s != d {
            srcIdx = s; dstIdx = d; startRow = 1
        }
        var pairs: [(String, String)] = []
        for row in rows.dropFirst(startRow) where row.count > max(srcIdx, dstIdx) {
            pairs.append((row[srcIdx], row[dstIdx]))
        }
        return pairs
    }
}

public enum TranslationTokens {
    // 控制符、格式占位和 HTML 标签必须原样保留，不能交给模型自行重建。
    private static let tokenRegex = try! NSRegularExpression(
        pattern: #"\\(?:[A-Za-z]+(?:\[[^\]\r\n]*\])?|#\[[^\]\r\n]*\]|[{}.!|><^$\\])|%\([^)\r\n]+\)[-+#0 ]*\d*(?:\.\d+)?[sdifxXo]|%(?:\d+\$)?[-+0 #]*\d*(?:\.\d+)?[sdif]|%\d+|%%|#[0-9A-Fa-f]{6}\b|\[[A-Za-z_][^\]\r\n]*\]|\{\{[^}\r\n]*\}\}|\{[^{}\r\n]*\}|<[^>\r\n]+>"#
    )

    private static let unknownPlaceholderRegex = try! NSRegularExpression(
        pattern: #"[⟦\[【⟨]\s*TSMG_[0-9_]+\s*[⟧\]】⟩]"#,
        options: [.caseInsensitive]
    )

    public static func tokens(_ text: String) -> [String] {
        let ns = text as NSString
        return tokenRegex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    /// 剥离控制符后若只剩空白、数字或标点（无任何文字字母/假名/汉字），无需送去翻译，避免模型胡言乱语。
    public static func shouldSkipTranslation(_ text: String) -> Bool {
        let ns = text as NSString
        let stripped = tokenRegex.stringByReplacingMatches(
            in: text,
            range: NSRange(location: 0, length: ns.length),
            withTemplate: ""
        )
        return !stripped.unicodeScalars.contains { CharacterSet.letters.contains($0) }
    }

    /// 允许中日文语序调整导致的控制符顺序变化，只要求控制符多重集完全一致，防止丢失或篡改。
    public static func validate(source: String, target: String) throws {
        guard !target.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              tokens(source).sorted() == tokens(target).sorted() else {
            throw AssistanceError.invalid(L10n.string("译文缺失或改变了游戏控制符／占位符。"))
        }
    }

    private static func protect(_ text: String, marker: (Int) -> String) -> (String, [String]) {
        let ns = text as NSString
        let matches = tokenRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var result = text
        for (i, match) in matches.enumerated().reversed() {
            if let range = Range(match.range, in: result) { result.replaceSubrange(range, with: marker(i)) }
        }
        return (result, matches.map { ns.substring(with: $0.range) })
    }

    public static func protect(_ text: String) -> (String, [String]) {
        protect(text) { "⟦TSMG_\($0)⟧" }
    }

    public static func restore(_ text: String, tokens: [String]) throws -> String {
        try restorePlaceholders(text, tokens: tokens, keyForIndex: { "TSMG_\($0)" })
    }

    /// 还原批内带行号占位符 `⟦TSMG_<line>_<index>⟧`，容忍模型轻微改写括号或插入空格。
    public static func restoreBatchItem(_ text: String, line: Int, tokens: [String]) throws -> String {
        try restorePlaceholders(text, tokens: tokens, keyForIndex: { "TSMG_\(line)_\($0)" })
    }

    private static func restorePlaceholders(
        _ text: String,
        tokens: [String],
        keyForIndex: (Int) -> String
    ) throws -> String {
        var result = text
        for (i, token) in tokens.enumerated() {
            let key = keyForIndex(i)
            let exact = "⟦\(key)⟧"
            if result.components(separatedBy: exact).count == 2 {
                result = result.replacingOccurrences(of: exact, with: token)
                continue
            }
            // 模型偶尔把 `⟦...⟧` 改成 `[...]` / `【...】` 或加入空格，仅在唯一匹配时容错还原。
            let escapedKey = NSRegularExpression.escapedPattern(for: key)
            let tolerant = try! NSRegularExpression(
                pattern: #"[⟦\[【⟨]\s*"# + escapedKey + #"\s*[⟧\]】⟩]"#,
                options: [.caseInsensitive]
            )
            let ns = result as NSString
            let matches = tolerant.matches(in: result, range: NSRange(location: 0, length: ns.length))
            guard matches.count == 1, let range = Range(matches[0].range, in: result) else {
                throw AssistanceError.invalid(L10n.string("翻译服务改变了受保护的占位符。"))
            }
            result.replaceSubrange(range, with: token)
        }
        let ns = result as NSString
        if result.contains("⟦TSMG_") ||
            unknownPlaceholderRegex.firstMatch(in: result, range: NSRange(location: 0, length: ns.length)) != nil {
            throw AssistanceError.invalid(L10n.string("翻译服务返回未知占位符。"))
        }
        return result
    }

    /// 面向传统机翻（Apple / DeepL / Google）的纯 ASCII 占位符保护，避免 Unicode 符号被机翻改写。
    public static func protectForMT(_ text: String) -> (String, [String]) {
        protect(text) { " XTSMG\($0)X " }
    }

    public static func restoreForMT(_ text: String, tokens: [String]) throws -> String {
        var result = text
        for (i, token) in tokens.enumerated() {
            let re = try! NSRegularExpression(pattern: #"\s*X\s*TSMG\s*\#(i)\s*X\s*"#, options: [.caseInsensitive])
            let ns = result as NSString
            let matches = re.matches(in: result, range: NSRange(location: 0, length: ns.length))
            guard matches.count == 1, let range = Range(matches[0].range, in: result) else {
                throw AssistanceError.invalid(L10n.string("翻译服务改变了受保护的占位符。"))
            }
            result.replaceSubrange(range, with: token)
        }
        return result
    }
}

public enum TranslationBackend: String, Codable, CaseIterable, Sendable, Identifiable {
    case ai
    case apple
    case deepl
    case google
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .ai: return L10n.string("AI 大模型")
        case .apple: return L10n.string("Apple 离线机翻（免费）")
        case .deepl: return L10n.string("DeepL / DeepLX")
        case .google: return L10n.string("Google 机翻（免费）")
        }
    }
}

public enum TranslationLanguageCodes {
    private enum Normalized {
        case zhHant, zhHans, en, ja, ko, custom(String)
        init(_ label: String) {
            let lower = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower.contains("繁") || lower == "zh-tw" || lower == "zh-hant" { self = .zhHant }
            else if lower.contains("中") || lower == "zh" || lower == "zh-cn" || lower == "zh-hans" { self = .zhHans }
            else if lower.contains("英") || lower.hasPrefix("en") { self = .en }
            else if lower.contains("日") || lower.hasPrefix("ja") { self = .ja }
            else if lower.contains("韩") || lower.contains("韓") || lower.hasPrefix("ko") { self = .ko }
            else { self = lower.isEmpty ? .zhHans : .custom(lower) }
        }
    }

    public static func googleTarget(_ label: String) -> String {
        switch Normalized(label) {
        case .zhHant: return "zh-TW"
        case .zhHans: return "zh-CN"
        case .en: return "en"
        case .ja: return "ja"
        case .ko: return "ko"
        case .custom(let raw): return raw
        }
    }

    public static func deeplTarget(_ label: String) -> String {
        switch Normalized(label) {
        case .zhHant: return "ZH-HANT"
        case .zhHans: return "ZH-HANS"
        case .en: return "EN"
        case .ja: return "JA"
        case .ko: return "KO"
        case .custom(let raw): return raw.uppercased()
        }
    }

    public static func appleIdentifier(_ label: String) -> String {
        switch Normalized(label) {
        case .zhHant: return "zh-Hant"
        case .zhHans: return "zh-Hans"
        case .en: return "en"
        case .ja: return "ja"
        case .ko: return "ko"
        case .custom(let raw): return raw
        }
    }
}

public struct TranslationProviderPreset: Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let endpoint: String
    public let defaultModel: String
    public let requiresKey: Bool
    public let recommendedConcurrency: Int
    public let recommendedBatchSize: Int

    public static let all: [TranslationProviderPreset] = [
        .init(id: "deepseek", name: "DeepSeek", endpoint: "https://api.deepseek.com/v1/chat/completions", defaultModel: "deepseek-chat", requiresKey: true, recommendedConcurrency: 6, recommendedBatchSize: 16),
        .init(id: "openai", name: "OpenAI", endpoint: "https://api.openai.com/v1/chat/completions", defaultModel: "gpt-4o-mini", requiresKey: true, recommendedConcurrency: 6, recommendedBatchSize: 16),
        .init(id: "gemini", name: "Google Gemini", endpoint: "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions", defaultModel: "gemini-2.5-flash", requiresKey: true, recommendedConcurrency: 6, recommendedBatchSize: 20),
        .init(id: "siliconflow", name: "SiliconFlow", endpoint: "https://api.siliconflow.cn/v1/chat/completions", defaultModel: "Qwen/Qwen2.5-72B-Instruct", requiresKey: true, recommendedConcurrency: 4, recommendedBatchSize: 16),
        .init(id: "sakura", name: "SakuraLLM (本地)", endpoint: "http://127.0.0.1:8080/v1/chat/completions", defaultModel: "sakura-14b-qwen2.5-v1.0", requiresKey: false, recommendedConcurrency: 2, recommendedBatchSize: 12),
        .init(id: "ollama", name: "Ollama (本地)", endpoint: "http://127.0.0.1:11434/v1/chat/completions", defaultModel: "qwen2.5:14b", requiresKey: false, recommendedConcurrency: 2, recommendedBatchSize: 12),
        .init(id: "lmstudio", name: "LM Studio (本地)", endpoint: "http://127.0.0.1:1234/v1/chat/completions", defaultModel: "local-model", requiresKey: false, recommendedConcurrency: 2, recommendedBatchSize: 12),
    ]
}

public struct TranslationServiceSettings: Codable, Sendable, Equatable {
    public var backend: TranslationBackend = .ai
    public var endpoint = ""
    public var model = ""
    public var sourceLanguage = "ja"
    public var targetLanguage = "简体中文"
    public var concurrency: Int = 4
    public var batchSize: Int = 16
    public var temperature: Double = 0.2
    public var customPrompt: String = ""
    public init() {}
    public var clampedConcurrency: Int { max(1, min(16, concurrency)) }
    public var clampedBatchSize: Int { max(1, min(40, batchSize)) }
    public var clampedTemperature: Double { max(0, min(1.5, temperature)) }
    public var isReadyForBackend: Bool {
        switch backend {
        case .apple, .google:
            return !targetLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .deepl:
            return url != nil && !targetLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .ai:
            return url != nil && !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !targetLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
    public var url: URL? {
        guard let u = URL(string: endpoint.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = u.host, u.user == nil, u.password == nil, u.query == nil, u.fragment == nil,
              u.scheme == "https" || (u.scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host)) else { return nil }
        return u
    }
    /// 从聊天补全地址推导 `/models` 地址，用于自动拉取可用模型列表。
    public var modelsURL: URL? {
        guard let u = url else { return nil }
        let path = u.path
        if let range = path.range(of: "/chat/completions", options: .backwards) {
            var components = URLComponents(url: u, resolvingAgainstBaseURL: false)
            components?.path = String(path[..<range.lowerBound]) + "/models"
            return components?.url
        }
        return u.deletingLastPathComponent().appendingPathComponent("models")
    }
}

public struct TranslationBatchItem: Sendable, Equatable {
    public var source: String
    public var context: String?
    public init(source: String, context: String? = nil) {
        self.source = source
        self.context = context
    }
}
