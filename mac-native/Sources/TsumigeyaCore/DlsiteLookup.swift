// 查找作品 DLsite 元数据的决策链。
//
// ① 路径里能提取到 RJ → 直接用 RJ 抓详情（最可靠）
// ② 提取不到 → 用游戏标题作关键词搜索
// ③ 搜索返回候选列表 → 由用户点选，不自动取首条
// ④ 都没有 → 提示手动输入 RJ
//
// 搜索用游戏标题而不是路径名：路径名常带版本号（如 `Unholy_maiden_Ver.1.0.10`）。
// 标题里的版本后缀会让搜索落空，因此清洗；清洗保持保守，宁可多候选也不洗空。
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
        var values = [original]
        var cleaned = original.replacingOccurrences(
            of: #"(?i)[\[【（(][^\]】）)]*(?:汉化|漢化|简体|繁体|中文|机翻|翻译|ver\.?|v\d)[^\]】）)]*[\]】）)]"#,
            with: " ", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        values.append(cleaned)
        return DLsitePageData.unique(values)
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

        // ① 去掉纯版本号（`Ver.1.0.10` / `v1.2.3` / `Ver1.0`）
        //    模式：`Ver` / `v` + 可选点号 + 数字串（可带多段）
        if let regex = try? NSRegularExpression(
            pattern: #"\s*(?:[Vv]er\.?|[Vv])\s*\d+(?:\.\d+)*\s*$"#) {
            let ns = value as NSString
            if let m = regex.firstMatch(
                in: value, range: NSRange(location: 0, length: ns.length)) {
                value = ns.replacingCharacters(in: m.range, with: "")
            }
        }

        // ② 去掉末尾「像版本标注」的括号块
        let versionMarkers = ["アップデート版", "更新版", "DL版", "完全版", "体験版",
                              "ver", "Ver", "版本", "汉化版", "重制版"]
        for open in ["【", "（", "(", "["] {
            let close: String
            switch open {
            case "【": close = "】"
            case "（": close = "）"
            case "(": close = ")"
            default: close = "]"
            }
            guard value.hasSuffix(close) else { continue }
            // 找配对的 open（从末尾往前）
            guard let range = value.range(of: open, options: .backwards) else { continue }
            let inner = String(value[range.upperBound..<value.index(before: value.endIndex)])
            // 只在内部含版本标记时才删（否则它是标题的一部分）
            if versionMarkers.contains(where: { inner.contains($0) }) {
                value = String(value[..<range.lowerBound])
                    .trimmingCharacters(in: .whitespaces)
            }
        }

        // ③ 压缩多余空白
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
