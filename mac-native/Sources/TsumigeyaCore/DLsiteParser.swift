// DLsite 页面解析（纯字符串操作，零网络）。
// 不能像常见抓法那样用非贪婪正则匹配 `var contents = {...}`：非贪婪 `*?` 遇到作品简介里的 `};` 会提前截断，
// 得到残缺 JSON → 元数据全空，而且不报错，用户会以为 DLsite 上没有这部作品。
// 所以必须做字符串感知的括号配对扫描：只在字符串之外计括号。
import Foundation

public enum DLsiteParser {

    // MARK: - 站点尾巴标记

    /// 站点自述的尾巴标记（`og:description` 里混进去的站点广告）。
    ///
    /// 站点自述的尾巴标记（`og:description` 里混进去的站点广告）。那个字段是「作品简介 + 站点广告」拼接的，
    /// 直接渲染会把广告贴到每一张卡片上，所以必须清洗。
    static let siteTailMarkers = [
        "「DLsite 同人",
        "DLsite は、",
        "国内最大級の二次元",
        "DLsiteは、",
    ]

    // MARK: - 简介清洗

    /// 清洗 `og:description`：剥掉站点自述的尾巴。全空返回 nil，视为无简介。
    public static func cleanupDescription(_ raw: String?) -> String? {
        guard let raw, !raw.trimmingCharacters(in: .whitespaces).isEmpty else {
            return nil
        }
        var cut = raw.count
        for marker in siteTailMarkers {
            if let range = raw.range(of: marker) {
                let index = raw.distance(from: raw.startIndex, to: range.lowerBound)
                if index < cut { cut = index }
            }
        }
        let cleaned = String(raw.prefix(cut))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    // MARK: - HTML 实体

    /// 极简 HTML 实体解码（`og:content` 里常见 `&amp;` / `&#xXXXX;`）。只处理这几种：
    /// DLsite 的 meta 字段里出现的就是它们，完整实体表 2000+ 项对这里没有收益。
    public static func decodeEntities(_ value: String) -> String {
        let named: [String: String] = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"",
            "apos": "'", "nbsp": " ",
        ]

        var result = ""
        var index = value.startIndex
        while index < value.endIndex {
            guard value[index] == "&" else {
                result.append(value[index])
                index = value.index(after: index)
                continue
            }
            // 找配对的 `;`
            guard let semi = value[index...].firstIndex(of: ";"),
                  value.distance(from: index, to: semi) <= 10 else {
                result.append(value[index])
                index = value.index(after: index)
                continue
            }
            let body = String(value[value.index(after: index)..<semi])

            if body.hasPrefix("#") {
                // 数字实体（`#123` 或 `#x1A`）
                let hex = body.hasPrefix("#x") || body.hasPrefix("#X")
                let numStr = hex ? String(body.dropFirst(2)) : String(body.dropFirst())
                if let code = Int(numStr, radix: hex ? 16 : 10),
                   let scalar = Unicode.Scalar(code) {
                    result.append(Character(scalar))
                    index = value.index(after: semi)
                    continue
                }
            } else if let replacement = named[body.lowercased()] {
                result.append(contentsOf: replacement)
                index = value.index(after: semi)
                continue
            }
            // 不认识的实体 → 原样保留
            result.append(value[index])
            index = value.index(after: index)
        }
        return result
    }

    // MARK: - 括号配对扫描（关键）

    /// 从 `start` 处的 `{` 做字符串感知的括号配对扫描，返回匹配的 `}` 下标（相对整个文本）。
    /// 只在字符串之外计括号，能正确跨过 `"note":"…};…"`：正则会在那里提前截断，而简介里什么字符都可能出现。
    public static func scanBalancedObject(_ text: String, from start: Int) -> Int? {
        let chars = Array(text)
        guard start < chars.count, chars[start] == "{" else { return nil }

        var depth = 0
        var inString = false
        var escaped = false

        for index in start..<chars.count {
            let char = chars[index]

            if inString {
                if escaped {
                    escaped = false
                    continue
                }
                if char == "\\" {
                    escaped = true
                    continue
                }
                if char == "\"" {
                    inString = false
                }
                continue
            }

            // 字符串之外
            if char == "\"" {
                inString = true
            } else if char == "{" {
                depth += 1
            } else if char == "}" {
                depth -= 1
                if depth == 0 { return index }
            }
        }
        return nil
    }

    /// 从 HTML 里提取 `var contents = {...};` 的 JSON 对象。
    ///
    /// 从 HTML 里提取 `var contents = {...};` 的 JSON 对象。必须找 `var contents`，不能只找 `contents`：
    /// 真实页面（RJ331590）里 `contents` 出现 7 次，前 6 次是 HTML class 名，只找 `contents` 会从无关位置往后找 `{`。
    /// 失败很隐蔽 —— meta 兜底仍然成功，界面看起来能用，但 `work_type` / `ageRating` 永远是空。
    public static func extractContentsJSON(_ html: String) -> JSONValue? {
        // 找 `var contents`（也接受 `let contents` / `contents =` 的变体）
        guard let varRange = html.range(of: "var contents") else { return nil }

        // 从 `var contents` 之后找第一个 `{`
        let after = html[varRange.upperBound...]
        guard let braceRel = after.firstIndex(of: "{") else { return nil }

        // 转成绝对下标（Array 索引）
        let braceAbs = html.distance(from: html.startIndex, to: braceRel)
        guard let endAbs = scanBalancedObject(html, from: braceAbs) else { return nil }

        // 切出 JSON 子串
        let jsonStart = html.index(html.startIndex, offsetBy: braceAbs)
        let jsonEnd = html.index(html.startIndex, offsetBy: endAbs + 1)
        let jsonText = String(html[jsonStart..<jsonEnd])

        guard let data = jsonText.data(using: .utf8),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return nil
        }
        return value
    }

    // MARK: - meta 提取

    /// 从 `var contents = {...}` 里解析出一部作品。作品数据在 `detail[0]` 里，不是顶层（顶层只是统计信息）。
    /// `image_main` 是协议相对 URL（`//img.dlsite.jp/...`），必须补 `https:`，`normalizeCoverUrl` 已处理。
    /// `rj` 优先于页面里的 `id`。
    public static func parseWork(
        from html: String, rj: String, fetchedAt: String
    ) -> DlsiteWork? {
        var work = DlsiteWork(rj: rj, fetchedAt: fetchedAt)

        let legacy = extractContentsJSON(html)?.objectValue?["detail"]?.arrayValue?.first?.objectValue
        let modern = DLsitePageData.nuxtProduct(html, rj: rj)
        let linked = DLsitePageData.productJSONLD(html)
        // 新旧结构都校验作品身份；推荐作品中的编号不能成为当前作品的身份凭据。
        let identities = [modern?["product_id"]?.stringValue, linked?["sku"]?.stringValue,
                          legacy?["id"]?.stringValue].compactMap { $0 }
        for id in identities { guard RJNumber.normalize(id) == rj else { return nil } }
        if identities.isEmpty {
            guard let canonical = canonicalURL(html), DlsiteLookup.workReference(canonical)?.rj == rj else { return nil }
        }

        // ① 先试 contents JSON（最可靠：结构化数据）
        if let first = legacy {

            work.title = first["name"]?.stringValue
            work.workType = first["work_type"]?.stringValue

            if let brand = first["brand"]?.stringValue, !brand.isEmpty {
                work.circle = brand
            }
            if let image = first["image_main"]?.stringValue {
                work.coverUrl = normalizeCoverUrl(image)
            }
        }

        // ② 退化到 meta（JSON 解析失败时）。必须有这条兜底：DLsite 改版会让 `var contents` 消失或换位置，
        // 而 meta 标签是给搜索引擎看的，改版时最可能保留。它也是社团名的唯一来源 —— JSON 里的
        // `brand` 是 RG 开头的 ID，名字只在 `og:title` 的 `[社团名]` 里。
        if let ogTitle = metaContent(html, property: "og:title") {
            let parsed = splitTitleAndCircle(ogTitle)
            // 标题：只有 JSON 没给才用（`name` 通常比 og:title 干净）
            if work.title == nil { work.title = parsed.title }
            // 社团：只要 meta 有名字就覆盖，哪怕 JSON 给了一个 RG 开头的 ID。
            if let circle = parsed.circle, !circle.isEmpty {
                work.circle = circle
            }
        }
        if work.coverUrl == nil {
            work.coverUrl = normalizeCoverUrl(metaContent(html, property: "og:image"))
        }
        if work.description == nil {
            work.description = cleanupDescription(
                metaContent(html, property: "og:description"))
        }

        if let cat = legacy?["category"]?.stringValue {
            work.ageRating = (cat == "maniax" || cat == "pro")
                ? "r18" : "general"
        }

        if let data = modern {
            work.title = data["work_name"]?.stringValue ?? work.title
            work.circle = data["maker"]?.objectValue?["maker_name"]?.stringValue ?? work.circle
            work.workType = data["work_type"]?.objectValue?["work_type_value"]?.stringValue ?? work.workType
            work.coverUrl = normalizeCoverUrl(data["image_main"]?.objectValue?["original_url"]?.stringValue) ?? work.coverUrl
            work.description = DLsitePageData.fullIntroduction(data["introductions"])
                ?? cleanupDescription(data["description"]?.stringValue) ?? work.description
            // 页面可在错误分区路径返回 200；产品 site_id 才是作品自身分区。
            let siteID = data["site_id"]?.stringValue
            work.category = siteID.flatMap { ["maniax", "home", "pro"].contains($0) ? $0 : nil }
                ?? DlsiteLookup.workReference(data["url"]?.stringValue ?? "")?.category
            if let age = data["age_category"]?.intValue { work.ageRating = age == 3 ? "r18" : (age == 2 ? "r15" : "general") }
            work.tags = (data["genres"]?.arrayValue ?? []).compactMap { $0.objectValue?["genre_name"]?.stringValue }
            work.languages = (data["work_languages"]?.arrayValue ?? []).compactMap(\.stringValue)
            work.series = data["title"]?.objectValue?["title_name"]?.stringValue
            work.supportedSystems = data["machine_list"]?.objectValue?["pc"]?.stringValue
            work.sampleImageURLs = (data["image_samples"]?.arrayValue ?? []).compactMap {
                normalizeCoverUrl($0.objectValue?["original_url"]?.stringValue)
            }
            for group in data["creators"]?.arrayValue ?? [] {
                let names = (group.objectValue?["creators"]?.arrayValue ?? []).compactMap { $0.objectValue?["name"]?.stringValue }
                if group.objectValue?["role"]?.stringValue == "voice_by" { work.voiceActors += names }
                else { work.creators += names }
            }
            if let epoch = data["release_date"]?.intValue {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone(identifier: "Asia/Tokyo")
                formatter.dateFormat = "yyyy-MM-dd"
                work.releaseDate = formatter.string(from: Date(timeIntervalSince1970: Double(epoch)))
            }
        }
        if let data = linked {
            work.title = work.title ?? data["name"]?.stringValue
            work.circle = work.circle ?? data["brand"]?.objectValue?["name"]?.stringValue
            work.description = work.description ?? cleanupDescription(data["description"]?.stringValue)
            let images = data["image"]?.arrayValue?.compactMap(\.stringValue)
                ?? [data["image"]?.stringValue].compactMap { $0 }
            work.coverUrl = work.coverUrl ?? images.first.flatMap(normalizeCoverUrl)
            if work.sampleImageURLs.isEmpty { work.sampleImageURLs = images.dropFirst().compactMap(normalizeCoverUrl) }
            work.category = work.category ?? DlsiteLookup.workReference(data["offers"]?.objectValue?["url"]?.stringValue ?? "")?.category
        }
        if let legacy {
            work.releaseDate = work.releaseDate ?? legacy["regist_date"]?.stringValue
            work.series = work.series ?? legacy["series_name"]?.stringValue
            work.category = work.category ?? legacy["category"]?.stringValue
            if work.languages.isEmpty, let language = legacy["lang_options"]?.stringValue { work.languages = [language] }
        }
        work.tags = DLsitePageData.unique(work.tags)
        work.creators = DLsitePageData.unique(work.creators)
        work.voiceActors = DLsitePageData.unique(work.voiceActors)
        work.sampleImageURLs = DLsitePageData.unique(work.sampleImageURLs)

        // 至少要有一个字段才算抓到
        let hasContent = work.title != nil || work.coverUrl != nil
        return hasContent ? work : nil
    }

    static func canonicalURL(_ html: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"<link\b[^>]*>"#, options: .caseInsensitive) else { return nil }
        let ns = html as NSString
        for match in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: match.range)
            if attribute(in: tag, name: "rel")?.lowercased() == "canonical" { return attribute(in: tag, name: "href") }
        }
        return nil
    }

    /// RJ 规范化（内部用，等同于 `RJNumber.normalize`）。
    static func normalizeRJ(_ value: String) -> String? {
        RJNumber.normalize(value)
    }

    /// 从 `og:title` 拆出标题与社团名。真实形态是 `标题 [社团] | DLsite`。
    /// 拆不动时不能丢内容（有些标题里就带方括号）：拆不出来就整个当 title，circle 留 nil。
    public static func splitTitleAndCircle(
        _ ogTitle: String
    ) -> (title: String?, circle: String?) {
        var value = ogTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        // 去掉站点后缀
        for suffix in [" | DLsite", "| DLsite"] {
            if let range = value.range(of: suffix, options: .backwards) {
                value = String(value[..<range.lowerBound])
                    .trimmingCharacters(in: .whitespaces)
            }
        }

        // 末尾的 ` [社团]`
        guard value.hasSuffix("]"),
              let openBracket = value.range(of: "[", options: .backwards) else {
            return (value.isEmpty ? nil : value, nil)
        }
        let title = String(value[..<openBracket.lowerBound])
            .trimmingCharacters(in: .whitespaces)
        let circle = String(value[openBracket.upperBound...])
            .replacingOccurrences(of: "]", with: "")
            .trimmingCharacters(in: .whitespaces)

        // 拆完标题为空，说明那个 `[...]` 是标题的一部分，不拆。
        guard !title.isEmpty else { return (value, nil) }
        return (title, circle.isEmpty ? nil : circle)
    }

    /// 从 HTML 里提取 `<meta property="..." content="...">`。属性顺序不固定，所以要按「同一标签内」匹配，
    /// 不能假设 `property` 在前。
    public static func metaContent(_ html: String, property: String) -> String? {
        // 找所有 `<meta ...>`，筛出含目标 property 的那个，再取它的 content
        let pattern = "<meta[^>]*>"
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: [.caseInsensitive]) else { return nil }

        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))

        for match in matches {
            let tag = ns.substring(with: match.range)
            guard tag.contains(property) else { continue }
            // 从这个标签里取 content
            if let content = attribute(in: tag, name: "content") {
                return decodeEntities(content)
            }
        }
        return nil
    }

    static func attribute(in tag: String, name: String) -> String? {
        for quote in ["\"", "'"] {
            // 用 `NSRegularExpression.escapedPattern` 或者直接手写两条正则，
            // 别用字符串插值拼转义 —— 那正是上面那个 bug 的来源。
            let pattern: String
            if quote == "\"" {
                pattern = name + "=\"([^\"]*)\""
            } else {
                pattern = name + "='([^']*)'"
            }
            guard let regex = try? NSRegularExpression(
                pattern: pattern, options: [.caseInsensitive]) else { continue }
            let ns = tag as NSString
            if let match = regex.firstMatch(
                in: tag, range: NSRange(location: 0, length: ns.length)),
               match.numberOfRanges >= 2 {
                return ns.substring(with: match.range(at: 1))
            }
        }
        return nil
    }

    // MARK: - 封面 URL 规范化

    /// 封面 host 白名单：封面 URL 来自外部页面，不能让它决定我们去请求任意地址。
    public static let allowedCoverHosts = [
        "img.dlsite.jp",
        "img.dlsite.jp:443",
    ]

    /// 规范化封面 URL。不是白名单 host、不是 https、或为空时返回 nil。
    public static func normalizeCoverUrl(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        // 协议相对 URL（`//img.dlsite.jp/...`）→ 补 https
        if value.hasPrefix("//") {
            value = "https:" + value
        }
        // `http://` → 强制 https（混用内容会让 mac 端拒绝加载）
        if value.hasPrefix("http://") {
            value = "https://" + value.dropFirst("http://".count)
        }

        guard let url = URL(string: value),
              let host = url.host,
              allowedCoverHosts.contains(host),
              url.scheme == "https" else {
            return nil
        }
        return url.absoluteString
    }
}
