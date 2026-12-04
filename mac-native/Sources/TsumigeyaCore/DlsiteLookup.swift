// DLsite 元数据查找：优先从路径提取 RJ，否则按清洗后的标题搜索并返回候选列表（不自动选首条）。
import Foundation

public enum DlsiteLookup {
    public struct WorkReference: Sendable, Equatable {
        public let rj: String
        public let category: String?
    }

    /// 链接只提取编号和站点分类，不请求用户输入的任意地址。
    public static func workReference(_ input: String) -> WorkReference? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let rj = RJNumber.normalize(text) { return WorkReference(rj: rj, category: nil) }
        let candidate = text.contains("://") ? text : "https://\(text)"
        guard let url = URL(string: candidate), ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              ["dlsite.com", "www.dlsite.com"].contains(url.host?.lowercased() ?? ""),
              let rj = RJNumber.candidates(in: url.path).first else { return nil }
        let category = url.path.split(separator: "/").first.map(String.init)
        guard let category, ["maniax", "home", "pro"].contains(category) else { return nil }
        return WorkReference(rj: rj, category: category)
    }

    /// 只有确实无结果才使用保守回退；不把标题截成单个常见词。
    public static func keywordVariants(_ input: String) -> [String] {
        let original = searchKeyword(from: input)
        guard !original.isEmpty else { return [] }
        var values = [original]

        var cleaned = original
        // 移除任意位置的汉化/版本/打包括号块
        cleaned = cleaned.replacingOccurrences(
            of: #"(?i)[\[【（(][^\]】）)]*(?:汉化|漢化|简体|繁体|簡体|繁體|中文|官中|机翻|機翻|精翻|翻译|翻譯|步兵|无修|無修|去码|去碼|完整版|修正版|ver\.?|v\d|chs|cht|dlc|全cg)[^\]】）)]*[\]】）)]"#,
            with: " ", options: .regularExpression)
        // 回退阶段剥离常见前缀社团括号（如 `[社团名] 作品名`），保留主标题
        if let strippedLeading = stripLeadingBracketIfFollowedByTitle(cleaned) {
            cleaned = strippedLeading
        }
        cleaned = cleaned.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "　", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty { values.append(cleaned) }

        // 若含副标题分隔符且主标题足够长，补充主标题作为最终回退
        if let mainTitle = extractMainTitle(from: cleaned.isEmpty ? original : cleaned) {
            values.append(mainTitle)
        }

        return Array(DLsitePageData.unique(values).prefix(3))
    }

    private static func stripLeadingBracketIfFollowedByTitle(_ text: String) -> String? {
        let pairs: [(String, String)] = [("[", "]"), ("【", "】"), ("(", ")"), ("（", "）")]
        var current = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var changed = false
        while true {
            var matched = false
            for (open, close) in pairs where current.hasPrefix(open) {
                guard let end = current.range(of: close, range: current.index(after: current.startIndex)..<current.endIndex) else { continue }
                let rest = String(current[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if rest.count >= 2 {
                    current = rest
                    changed = true
                    matched = true
                    break
                }
            }
            if !matched { break }
        }
        return changed ? current : nil
    }

    private static func extractMainTitle(from text: String) -> String? {
        let delimiters = [" 〜", "〜", " ～", "～", " - ", " — ", " ― ", "：", ": "]
        for delimiter in delimiters {
            if let range = text.range(of: delimiter) {
                let candidate = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if candidate.count >= 4 && candidate.count < text.count {
                    return candidate
                }
            }
        }
        return nil
    }


    /// 找到元数据的下一步。
    public enum Step: Sendable, Equatable {
        /// 路径里有 RJ → 直接抓这个 RJ。
        case byRJ(String)
        /// 没有 RJ → 用这个关键词搜索。
        case byKeyword(String)
        /// 连关键词都没有（标题和路径都洗空了）→ 让用户手动输入。
        case manual
    }

    /// 决定下一步怎么查。
    ///
    /// - Parameters:
    ///   - gamePath: 游戏的 gamePath
    ///   - gameTitle: 游戏标题（用户可改的显示名）
    ///   - fileManager: 注入用
    public static func plan(
        gamePath: String, gameTitle: String,
        fileManager: FileManager = .default
    ) -> Step {
        // ① RJ 优先
        let detected = RJNumber.detectFromPath(
            gamePath: gamePath, fileManager: fileManager)
        if let rj = detected.first {
            return .byRJ(rj)
        }

        // ② 没有 RJ → 用清洗过的标题搜
        let keyword = gameTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? fallbackKeyword(fromPath: gamePath) : searchKeyword(from: gameTitle)
        if !keyword.isEmpty {
            return .byKeyword(keyword)
        }

        // ③ 标题也洗空了 → 手动
        return .manual
    }

    /// 把游戏标题洗成适合搜索的关键词。
    ///
    /// 去掉版本号后缀（`Ver.1.0.10` / `v1.2` / `Ver1.0`）；
    /// 只删末尾且内部含版本标记的括号副标题（`【…】` / `（…）` / `[…]`）；
    /// 压缩多余空白。主标题内部的括号属于标题本身，保留。
    ///
    /// 保守原则：宁可搜到更多候选，也不要洗过头导致一条都搜不到。
    public static func searchKeyword(from title: String) -> String {
        var value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return "" }

        // 循环剥离前导 RJ/VJ 编号与明显的打包/汉化/日期标签，不动作品自带前缀（如 `【限定】`）
        let leadingCodeRegex = try? NSRegularExpression(pattern: #"^(?:[\[【（(]?\s*(?:[Rr][Jj]|[Vv][Jj])[\s\-_]*\d{6,8}\s*[\]】）)]?[\s\-_]*)+"#)
        let leadingNoiseMarkers = [
            "汉化", "漢化", "机翻", "機翻", "精翻", "官中", "中文", "简体", "繁体", "簡体", "繁體",
            "步兵", "无修", "無修", "去码", "去碼", "ai翻", "gpt", "dl版"
        ]
        let bracketPairs: [(String, String)] = [("【", "】"), ("（", "）"), ("(", ")"), ("[", "]")]
        while true {
            var strippedLeading = false
            if let leadingCodeRegex {
                let ns = value as NSString
                if let match = leadingCodeRegex.firstMatch(in: value, range: NSRange(location: 0, length: ns.length)) {
                    let rest = ns.replacingCharacters(in: match.range, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !rest.isEmpty && rest != value {
                        value = rest
                        strippedLeading = true
                    }
                }
            }
            for (open, close) in bracketPairs where value.hasPrefix(open) {
                guard let end = value.range(of: close, range: value.index(after: value.startIndex)..<value.endIndex) else { continue }
                let inner = String(value[value.index(after: value.startIndex)..<end.lowerBound])
                let lower = inner.lowercased()
                let isDateStamp = inner.range(of: #"^\d{6,8}$"#, options: .regularExpression) != nil
                if isDateStamp || leadingNoiseMarkers.contains(where: { lower.contains($0) }) {
                    let rest = String(value[end.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !rest.isEmpty {
                        value = rest
                        strippedLeading = true
                        break
                    }
                }
            }
            if !strippedLeading { break }
        }

        // 循环清理末尾的版本号、打包括号块和独立噪点词，避免 `游戏名 [汉化版] v1.2` 只剥掉一层
        let trailingBracketMarkers = [
            "アップデート版", "更新版", "dl版", "完全版", "体験版", "ver", "版本",
            "汉化", "漢化", "重制版", "中文", "官中", "简体", "繁体", "簡体", "繁體",
            "机翻", "機翻", "精翻", "翻译", "翻譯", "步兵", "无修", "無修", "去码", "去碼",
            "完整版", "修正版", "最终版", "最終版", "steam版", "pc版", "dlc", "全cg",
            "存档", "存檔", "作弊", "修改", "chs", "cht"
        ]
        let versionRegex = try? NSRegularExpression(pattern: #"\s*(?:[Vv]er\.?|[Vv]|[Bb]uild\s*)\s*\d+(?:\.\d+)*[a-zA-Z]?\s*$"#)
        let bareNoiseRegex = try? NSRegularExpression(pattern: #"\s+(?:官中|中文版|汉化版|漢化版|机翻版|精翻版|无修版|無修版|步兵版|去码版|完整版|修正版|简体中文|繁体中文)\s*$"#)

        while true {
            let before = value

            if let versionRegex {
                let ns = value as NSString
                if let m = versionRegex.firstMatch(in: value, range: NSRange(location: 0, length: ns.length)) {
                    value = ns.replacingCharacters(in: m.range, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }

            for (open, close) in bracketPairs {
                guard value.hasSuffix(close),
                      let range = value.range(of: open, options: .backwards) else { continue }
                let inner = String(value[range.upperBound..<value.index(before: value.endIndex)])
                let lower = inner.lowercased()
                let isVersionLike = lower.range(of: #"^v\d"#, options: .regularExpression) != nil
                if isVersionLike || trailingBracketMarkers.contains(where: { lower.contains($0) }) {
                    value = String(value[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }

            if let bareNoiseRegex {
                let ns = value as NSString
                if let m = bareNoiseRegex.firstMatch(in: value, range: NSRange(location: 0, length: ns.length)) {
                    let stripped = ns.replacingCharacters(in: m.range, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !stripped.isEmpty { value = stripped }
                }
            }

            if value == before { break }
        }

        // 压缩多余空白
        if let regex = try? NSRegularExpression(pattern: #"\s{2,}"#) {
            let ns = value as NSString
            value = regex.stringByReplacingMatches(
                in: value, range: NSRange(location: 0, length: ns.length),
                withTemplate: " ")
        }

        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 从路径推断一个「可能是游戏名」的目录名（标题为空时的兜底）。
    ///
    /// 只在 `gameTitle` 为空时使用。名称比标题脏（带版本号 / 下划线），但总比搜不到好。
    public static func fallbackKeyword(fromPath gamePath: String) -> String {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: gamePath, isDirectory: &isDirectory)
        let dir = exists && isDirectory.boolValue ? gamePath : DetectPath.gameDirForFiles(gamePath)
        let name = (dir as NSString).lastPathComponent
        // 下划线 / 连字符 → 空格（`Unholy_maiden` → `Unholy maiden`）
        let cleaned = name
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
        return searchKeyword(from: cleaned)
    }
}
