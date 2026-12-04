// DLsite 按名字搜索（解析 + URL 构造）。搜索只返回候选列表，由用户点选，绝不自动选第一条：
// 搜 `Karryn` 返回正片 + 3 个 DLC，别的关键词首条经常不是目标作品（同名续作、DLC、合集），
// 自动取第一条等于拿错的封面与简介。
// 结构化锚点优先于 href 正则：结果页每个作品都带 `data-list_item_product_id="RJ…"`，
// 同一 RJ 在整条记录里重复 5 次（缩略图 / 链接 / 购物车按钮），必须按 RJ 去重；
// 纯 href 正则会把按钮文案里的 RJ 也扫进来。
import Foundation

public enum DLsiteSearch {

    /// 搜索结果上限（DLsite 一页 25 条，取前 20）。
    public static let resultLimit = 20

    // MARK: - URL

    /// 构造搜索 URL。唯一有效的格式是 `https://www.dlsite.com/{category}/fsr/=/keyword/{编码关键词}/`：
    /// 末尾必须保留 `/` 再接 `?locale=`，否则 DLsite 路由会把 `?locale=...` 吞进搜索关键词；
    /// 空格必须编码为 `+`（`%20` 会触发站点 403）。
    public static func searchURL(
        keyword: String, category: String = "maniax", language: MetadataLanguage? = nil
    ) -> String? {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // category 白名单式校验（只允许小写字母）
        let safeCategory = category.unicodeScalars.allSatisfy {
            (0x61...0x7A).contains($0.value)
        } && !category.isEmpty ? category : "maniax"

        let words = trimmed.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%+"))
        let encodedParts = words.compactMap { $0.addingPercentEncoding(withAllowedCharacters: allowed) }
        guard encodedParts.count == words.count, !encodedParts.isEmpty else { return nil }
        let encoded = encodedParts.joined(separator: "+")

        return "https://www.dlsite.com/\(safeCategory)/fsr/=/keyword/\(encoded)/" + (language.map { "?locale=" + $0.rawValue } ?? "")
    }

    /// 结果页判据：`<title>` 含「検索結果」。搜不到时 DLsite 返回的是普通页面而不是空列表，
    /// 直接解析会得到空结果，用户分不清「没有这个作品」与「解析失败」。
    public static func isResultPage(_ html: String) -> Bool {
        guard let title = extractTitle(html) else { return false }
        return ["検索結果", "搜索结果", "搜尋結果", "search results", "검색결과", "검색 결과"].contains { title.lowercased().contains($0) }
    }

    /// 提取 `<title>` 内容。
    public static func extractTitle(_ html: String) -> String? {
        guard let start = html.range(of: "<title", options: .caseInsensitive),
              let gt = html.range(of: ">", range: start.upperBound..<html.endIndex),
              let end = html.range(
                of: "</title>", options: .caseInsensitive,
                range: gt.upperBound..<html.endIndex) else {
            return nil
        }
        return String(html[gt.upperBound..<end.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 解析

    /// 一条搜索结果。
    public struct Hit: Sendable, Equatable, Identifiable {
        public var id: String { rj }
        public let category: String
        /// 规范化大写（`RJ331590`）。
        public let rj: String
        /// 标题（已过滤噪音）。
        public let title: String
        /// 社团名（`maker_name` 块）。
        public let circle: String?
        /// 封面（已归一化到 https + 白名单）。
        public let coverUrl: String?
        /// 页面里的顺序（保持 DLsite 的排序，不重排 —— 相关性是它算的）。
        public let order: Int

        public init(
            rj: String, title: String, circle: String?,
            coverUrl: String?, order: Int, category: String = "maniax"
        ) {
            self.category = category
            self.rj = rj
            self.title = title
            self.circle = circle
            self.coverUrl = coverUrl
            self.order = order
        }
    }

    /// 解析搜索结果页。返回按 RJ 去重、保持页面顺序的候选列表：DLsite 的排序是它算的相关性，
    /// 重排会打乱那个信号。
    public static func parse(
        _ html: String, limit: Int = DLsiteSearch.resultLimit
    ) -> [Hit] {
        guard !html.isEmpty else { return [] }

        // ① 找所有结构化锚点（`data-list_item_product_id="RJ…"`）
        let anchors = anchorPositions(in: html)
        guard !anchors.isEmpty else {
            return []
        }

        var hits: [Hit] = []
        var seen: Set<String> = []

        for (index, anchor) in anchors.enumerated() {
            // 这条记录的文本范围：从本锚点到下一个锚点
            let start = anchor.range.location
            let end = index + 1 < anchors.count
                ? anchors[index + 1].range.location
                : (html as NSString).length
            guard start < end else { continue }

            let chunk = substring(html, from: start, to: end)
            guard let rj = RJNumber.normalize(anchor.rj) else { continue }
            // ② 按 RJ 去重（同一 RJ 在整条记录里重复 5 次）
            guard !seen.contains(rj) else { continue }
            seen.insert(rj)

            // ③ 标题：`work_name` 块的 `<a title="...">`
            guard let title = extractWorkName(chunk), !title.isEmpty else { seen.remove(rj); continue }
            // ④ 社团：`maker_name` 块
            let circle = extractCircle(chunk)
            // ⑤ 封面：`img_main`（240x240 缩略图）
            let cover = extractCover(chunk)

            hits.append(Hit(
                rj: rj, title: title, circle: circle,
                coverUrl: cover, order: index))

            if hits.count >= limit { break }
        }

        return hits
    }

    // MARK: - 锚点

    public struct Anchor: Sendable {
        public let rj: String
        let range: NSRange
    }

    /// 找所有结构化锚点（`data-list_item_product_id="RJ331590"`）。用正则找是因为要位置，
    /// 切记录范围要用。
    public static func anchorPositions(in html: String) -> [Anchor] {
        let pattern = "data-list_item_product_id=\"([^\"]+)\""
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }

        let ns = html as NSString
        let matches = regex.matches(
            in: html, range: NSRange(location: 0, length: ns.length))

        return matches.compactMap { match in
            guard match.numberOfRanges >= 2 else { return nil }
            let rj = ns.substring(with: match.range(at: 1))
            return Anchor(rj: rj, range: match.range)
        }
    }

    // MARK: - 字段提取

    /// 从一条记录里提取标题（`work_name` 块的 `title` 属性）。必须解码 HTML 实体（`&#039;` → `'`），
    /// 否则标题里会出现 `&#039;`。
    static func extractWorkName(_ chunk: String) -> String? {
        guard let blockStart = chunk.range(of: "class=\"work_name\""),
              let blockEnd = chunk.range(
                of: "</dd>", range: blockStart.upperBound..<chunk.endIndex) else {
            return nil
        }
        let block = String(chunk[blockStart.lowerBound..<blockEnd.upperBound])

        // 优先 `title` 属性（比标签内文本干净：不带嵌套 div 的空白）
        if let title = firstAttribute(in: block, name: "title") {
            let decoded = DLsiteParser.decodeEntities(title)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !decoded.isEmpty { return decoded }
        }
        return nil
    }

    /// 从一条记录里提取社团名（`maker_name` 块）。
    static func extractCircle(_ chunk: String) -> String? {
        // 从 `class="maker_name"` 之后才开始找 `</dd>`：最后一条记录的 chunk 范围会延伸到文件末尾，
        // 里面还可能含 `</div></body></html>`。必须明确限定「这条 `maker_name` 块的 `</dd>`」，找不到就返回 nil。
        guard let blockStart = chunk.range(of: "class=\"maker_name\""),
              let blockEnd = chunk.range(
                of: "</dd>", range: blockStart.upperBound..<chunk.endIndex) else {
            return nil
        }
        let block = String(chunk[blockStart.lowerBound..<blockEnd.upperBound])

        // 标签之间的文本（`<a ...>社团名</a>`）。必须先从 `<dd class="maker_name"` 之后定位到 `<a`，
        // 再从 `<a` 往后找 `>`：从 block 开头找第一个 `>` 会落在 `<dd ...>` 的结尾，切出来的文本混进整个 a 标签。
        guard let classRange = block.range(of: "class=\"maker_name\"") else {
            return nil
        }
        guard let aStart = block.range(of: "<a",
                                       range: classRange.upperBound..<block.endIndex) else {
            return nil
        }
        guard let gt = block.range(of: ">", range: aStart.upperBound..<block.endIndex),
              let close = block.range(of: "</a>",
                                      range: gt.upperBound..<block.endIndex) else {
            return nil
        }
        let raw = String(block[gt.upperBound..<close.lowerBound])
        let decoded = DLsiteParser.decodeEntities(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }

    /// 从一条记录里提取封面。真实结构里缩略图是 `//img.dlsite.jp/.../RJ331590_img_main_240x240.webp`，
    /// 搜索页只给缩略图，列表里不需要大图。
    static func extractCover(_ chunk: String) -> String? {
        // 找第一个 `img.dlsite.jp` 的图片地址
        guard let range = chunk.range(of: "//img.dlsite.jp/") else { return nil }
        // 往后找引号结束
        let rest = chunk[range.lowerBound...]
        guard let quote = rest.firstIndex(where: { $0 == "'" || $0 == "\"" }) else {
            return nil
        }
        let raw = String(rest[..<quote])
        return DLsiteParser.normalizeCoverUrl(raw)
    }

    /// 从一段文本里取第一个 `name="value"` 或 `name='value'`。
    static func firstAttribute(in text: String, name: String) -> String? {
        for quote in ["\"", "'"] {
            let pattern: String
            if quote == "\"" {
                pattern = name + "=\"([^\"]*)\""
            } else {
                pattern = name + "='([^']*)'"
            }
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = text as NSString
            if let match = regex.firstMatch(
                in: text, range: NSRange(location: 0, length: ns.length)),
               match.numberOfRanges >= 2 {
                return ns.substring(with: match.range(at: 1))
            }
        }
        return nil
    }

    /// 按 UTF-16 偏移切子串（`NSRange` 的单位）。不能用 `String.prefix(n)`：那是按 Character 数，对不上。
    static func substring(_ text: String, from: Int, to: Int) -> String {
        let ns = text as NSString
        let length = ns.length
        let start = min(max(0, from), length)
        let end = min(max(start, to), length)
        return ns.substring(with: NSRange(location: start, length: end - start))
    }
}
