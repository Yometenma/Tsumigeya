// DLsite 元数据的数据模型与本地判据（纯函数，零网络）。
//
// RJ 提取与 HTML 解析是纯字符串操作，可单测；网络抓取在 `DLsiteClient` 中单独验证。
// 元数据旁挂 `library-meta.json`，只解析 contents JSON，搜索不自动取首条。
import Foundation

// MARK: - RJ 号

public enum RJNumber {

    /// 校验并规范化 DLsite 作品编号（RJ / VJ）。
    ///
    /// 接受 `RJ294126` / `rj294126` / `RJ-294126` / `294126` / `VJ01001234`。
    ///
    /// - Returns: 规范化后的 `RJ<6-8位数字>` 或 `VJ<6-8位数字>`；非法返回 nil。
    public static func normalize(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let pattern = #"^(?:([Rr][Jj]|[Vv][Jj])[\s\-_]*)?(\d{6,8})$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, range: range),
              match.numberOfRanges >= 3,
              let digitsRange = Range(match.range(at: 2), in: trimmed) else {
            return nil
        }
        let prefix: String
        if match.range(at: 1).location != NSNotFound,
           let prefixRange = Range(match.range(at: 1), in: trimmed) {
            prefix = trimmed[prefixRange].uppercased()
        } else {
            prefix = "RJ"
        }
        return "\(prefix)\(trimmed[digitsRange])"
    }

    /// 编号对应的推荐检索分区顺序：VJ 属于商业作品区 `pro`，其余优先 `maniax`。
    public static func preferredCategories(for code: String) -> [String] {
        code.uppercased().hasPrefix("VJ") ? ["pro", "maniax", "home"] : ["maniax", "home", "pro"]
    }

    /// 从任意文本里提取 RJ / VJ 号候选（按出现顺序去重）。
    ///
    /// 不加词边界前缀：`RJ294126` 常紧跟中文或下划线，加 `\b` 会漏匹配
    /// （`_` 在正则里算单词字符）。尾部必须有 `(?!\d)`，否则 9 位数字会被截成 8 位编号。
    public static func candidates(in value: String?) -> [String] {
        guard let value, !value.isEmpty else { return [] }

        let pattern = #"([Rr][Jj]|[Vv][Jj])[\s\-_]*(\d{6,8})(?!\d)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }

        var found: [String] = []
        let ns = value as NSString
        let matches = regex.matches(in: value, range: NSRange(location: 0, length: ns.length))

        for match in matches {
            guard match.numberOfRanges >= 3 else { continue }
            let prefix = ns.substring(with: match.range(at: 1)).uppercased()
            let digits = ns.substring(with: match.range(at: 2))
            let code = "\(prefix)\(digits)"
            if !found.contains(code) { found.append(code) }
        }
        return found
    }

    /// 从游戏路径猜 RJ 号。
    ///
    /// 优先级：目录名 → 路径各段（由深到浅）→ readme 头部。
    ///
    /// - Returns: 按优先级排序的候选。UI 默认取 `[0]`，出现多个不同 RJ 时交由用户选择。
    public static func detectFromPath(
        gamePath: String,
        maxReadmeBytes: Int = 256 * 1024,
        maxReadmeFiles: Int = 4,
        fileManager: FileManager = .default
    ) -> [String] {
        guard !gamePath.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }

        // 路径可能是文件（Game.exe）或目录
        var dir = gamePath
        var isDir: ObjCBool = false
        if fileManager.fileExists(atPath: gamePath, isDirectory: &isDir), !isDir.boolValue {
            dir = (gamePath as NSString).deletingLastPathComponent
        }

        var found: [String] = []
        func consider(_ text: String) {
            for rj in candidates(in: text) where !found.contains(rj) {
                found.append(rj)
            }
        }

        // ① 目录名
        consider((dir as NSString).lastPathComponent)

        // ② 路径各段（从深到浅）
        for segment in dir.components(separatedBy: "/").reversed() where !segment.isEmpty {
            consider(segment)
        }

        // ③ readme（只读头部）
        let readmeFiles = listReadmeFiles(dir: dir, limit: maxReadmeFiles, fm: fileManager)
        for file in readmeFiles {
            let head = readHead(file: file, limit: maxReadmeBytes, fm: fileManager)
            consider(head)
        }

        return found
    }

    /// 列出目录里以 `readme` 开头的文件（大小写不敏感，最多 `limit` 个）。
    static func listReadmeFiles(
        dir: String, limit: Int, fm: FileManager
    ) -> [String] {
        guard limit > 0, let names = try? fm.contentsOfDirectory(atPath: dir) else { return [] }
        var out: [String] = []
        for name in names.sorted() {
            let lower = name.lowercased()
            let prefixes = ["readme", "read me", "read_me", L10n.string("お読み"), "はじめに", L10n.string("说明"), L10n.string("説明"), L10n.string("讀我"), L10n.string("必读")]
            guard prefixes.contains(where: { lower.hasPrefix($0) }) || lower.hasSuffix(".url") else { continue }
            let full = (dir as NSString).appendingPathComponent(name)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: full, isDirectory: &isDir), !isDir.boolValue else {
                continue
            }
            out.append(full)
            if out.count >= limit { break }
        }
        return out
    }

    /// 只读文件头部若干字节。
    ///
    /// readme 可能达数百 KB 而 RJ 号总在开头附近，整份读入既浪费内存又可能阻塞 UI。
    static func readHead(file: String, limit: Int, fm: FileManager) -> String {
        guard let handle = FileHandle(forReadingAtPath: file) else { return "" }
        defer { try? handle.close() }
        let data = handle.readData(ofLength: limit)
        // RJ 是 ASCII；Latin-1 兜底只用于提取编号，不把乱码当作标题。
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }
}

// MARK: - 元数据

/// DLsite 抓下来的一部作品。
///
public struct DlsiteWork: Sendable, Equatable {
    /// RJ 号（`RJ294126`）。
    public var rj: String
    /// 完整标题（可能带副标题）。
    public var title: String?
    /// 标题副标题。
    public var titleSub: String?
    /// 社团名。
    public var circle: String?
    /// 封面 URL（必须已在 `img.dlsite.jp` 白名单内）。
    public var coverUrl: String?
    /// 作品类型码（`ADV` / `RPG` / `SLN` ...）。
    public var workType: String?
    /// 年龄分级（`general` / `r18`）。
    public var ageRating: String?
    /// 简介（已清洗）。
    public var description: String?
    /// 抓取时刻（ISO 8601）。
    public var fetchedAt: String

    public var category: String?
    public var releaseDate: String?
    public var series: String?
    public var tags: [String]
    public var languages: [String]
    public var sampleImageURLs: [String]
    public var creators: [String]
    public var voiceActors: [String]
    public var supportedSystems: String?
    /// nil 表示旧版 DLsite 资料；外部资料不使用或伪造 RJ。
    public var source: String? = nil
    public var externalID: String? = nil
    public var sourceURLs: [String] = []
    public var metadataLanguage: String? = nil
    public var requestedLanguage: String? = nil
    public var fieldEvidence: [String: String] = [:]
    public var isExternal: Bool {
        guard let source, !source.isEmpty else { return false }
        return source != "dlsite"
    }
    /// 非 DLsite 但可免费直连刷新的原生平台（Steam / VNDB / itch.io）。
    public var isNativeDirectSource: Bool {
        ["steam", "vndb", "itch"].contains(source ?? "")
    }
    public var identity: String {
        if let source, ["steam", "vndb", "itch"].contains(source) {
            return "\(source):" + (externalID ?? sourceURLs.first ?? "")
        }
        return isExternal ? "external:" + (externalID ?? sourceURLs.first ?? "") : "dlsite:" + rj
    }
    public var sourceLabel: String {
        switch source {
        case "steam": return "Steam"
        case "vndb": return "VNDB"
        case "itch": return "itch.io"
        case "manual": return L10n.string("手动填写")
        case "external": return L10n.string("外部页面 · AI 整理")
        default: return "DLsite"
        }
    }
    public var pageURL: String? { isExternal ? sourceURLs.first : DLsiteService.pageURL(category: category ?? (rj.uppercased().hasPrefix("VJ") ? "pro" : "maniax"), rj: rj, language: metadataLanguage.flatMap(MetadataLanguage.init(rawValue:))) }


    public init(
        rj: String, title: String? = nil, titleSub: String? = nil,
        circle: String? = nil, coverUrl: String? = nil,
        workType: String? = nil, ageRating: String? = nil,
        description: String? = nil, fetchedAt: String,
        category: String? = nil,
        releaseDate: String? = nil,
        series: String? = nil,
        tags: [String] = [],
        languages: [String] = [],
        sampleImageURLs: [String] = [],
        creators: [String] = [],
        voiceActors: [String] = [],
        supportedSystems: String? = nil
    ) {
        self.rj = rj
        self.title = title
        self.titleSub = titleSub
        self.circle = circle
        self.coverUrl = coverUrl
        self.workType = workType
        self.ageRating = ageRating
        self.description = description
        self.fetchedAt = fetchedAt
        self.category = category
        self.releaseDate = releaseDate
        self.series = series
        self.tags = tags
        self.languages = languages
        self.sampleImageURLs = sampleImageURLs
        self.creators = creators
        self.voiceActors = voiceActors
        self.supportedSystems = supportedSystems
    }
}

/// 用户手动改过的字段（刷新时不覆盖）。
public enum EditedFields {
    /// 哪些字段被用户改过（存成 `[String]`）。
    ///
    /// `rj` 不在可编辑列表内：改 RJ 等于换一部作品，应在查找界面重新确认。
    public static let editable = [
        "title", "titleSub", "circle", "coverUrl",
        "workType", "ageRating", "description", "releaseDate", "series", "tags", "languages",
        "creators", "voiceActors", "supportedSystems",
    ]

    /// 合并新旧元数据：被用户改过的字段刷新时不覆盖。
    ///
    /// 用户手改的值优先于新抓取结果，避免刷新把自定义标题改回去。
    public static func merge(
        old: DlsiteWork?, incoming: DlsiteWork, edited: Set<String>
    ) -> DlsiteWork {
        guard let old, old.identity == incoming.identity else { return incoming }

        var result = incoming
        // 被编辑过的字段 → 沿用旧值
        if edited.contains("title") { result.title = old.title }
        if edited.contains("titleSub") { result.titleSub = old.titleSub }
        if edited.contains("circle") { result.circle = old.circle }
        if edited.contains("coverUrl") { result.coverUrl = old.coverUrl }
        if edited.contains("workType") { result.workType = old.workType }
        if edited.contains("ageRating") { result.ageRating = old.ageRating }
        if edited.contains("description") { result.description = old.description }
        if edited.contains("releaseDate") { result.releaseDate = old.releaseDate }
        if edited.contains("series") { result.series = old.series }
        if edited.contains("tags") { result.tags = old.tags }
        if edited.contains("languages") { result.languages = old.languages }
        if edited.contains("creators") { result.creators = old.creators }
        if edited.contains("voiceActors") { result.voiceActors = old.voiceActors }
        if edited.contains("supportedSystems") { result.supportedSystems = old.supportedSystems }

        result.fieldEvidence = result.fieldEvidence.filter { key, _ in
            !edited.contains(String(key.split(separator: ".").first ?? ""))
        }

        // RJ 永远以 incoming 为准（不可编辑，是作品的唯一标识）
        result.rj = incoming.rj
        return result
    }
}
