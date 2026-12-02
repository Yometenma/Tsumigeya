// DLsite 抓取层（网络 + 缓存 + 限速）。
//
// 三条约束：
// ① 限速：两次请求至少间隔 800ms，避免连续刷新变成密集请求。
// ② 缓存：`<dataDir>/dlsite/<RJ>.json`，TTL 内直接命中，超时才重抓。
// ③ 错误返回结构化结果而非抛异常，调用方据此区分断网 / 状态码 / 解析失败。
//
// 本层依赖真实网络，与纯字符串解析器分开，便于注入假实现验证。
import Foundation

// MARK: - 传输抽象

/// 抓取传输（测试可以注入假实现）。
public protocol DLsiteTransport: Sendable {
    /// 请求一个 URL，返回 (状态码, 响应体)。
    ///
    /// 不做 redirect 处理：作品下架会 302 到首页，由 `parseWork` 的 RJ 校验发现，
    /// 比解析 redirect 链更可靠。
    func fetch(url: String, timeout: TimeInterval) async throws -> (status: Int, body: String)
}

/// 用 `URLSession` 的实现（生产环境）。
public struct DLsiteURLTransport: DLsiteTransport {
    public init() {}

    public func fetch(
        url: String, timeout: TimeInterval
    ) async throws -> (status: Int, body: String) {
        guard let parsed = URL(string: url) else {
            throw DLsiteError.invalidURL(url)
        }
        var request = URLRequest(url: parsed)
        request.timeoutInterval = timeout
        // 不使用系统 `URLCache`：本层已有 `<dataDir>/dlsite/<RJ>.json` + TTL + `refresh` 开关。
        // 两套缓存叠加时，`URLSession.shared` 的 `.useProtocolCachePolicy` 会让强制刷新
        // 命中磁盘缓存里的旧 HTML，页面看着刷新了但内容没变。
        request.cachePolicy = .reloadIgnoringLocalCacheData
        // 伪装成浏览器 UA：DLsite 对无 UA 的请求返回 403，默认的 URLSession UA 会被当作脚本。
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
            + "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Safari/537.36",
            forHTTPHeaderField: "User-Agent")
        let locale = URLComponents(url: parsed, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "locale" }?.value.flatMap(MetadataLanguage.init(rawValue:))
        request.setValue(locale?.httpLanguage ?? "ja-JP", forHTTPHeaderField: "Accept-Language")

        request.setValue("adultchecked=1" + (locale.map { "; locale=" + $0.rawValue } ?? ""), forHTTPHeaderField: "Cookie")


        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let body = String(data: data, encoding: .utf8) ?? ""
        return (status, body)
    }
}

// MARK: - 错误

public enum DLsiteError: Error, Sendable, Equatable {
    case storage(String)
    case cancelled
    case verificationRequired
    /// URL 构造失败（RJ 或分类不合法）。
    case invalidURL(String)
    /// 网络层失败（断网 / 代理没开 / 超时）。
    case network(String)
    /// HTTP 状态码非 200。
    case httpStatus(Int)
    /// 抓到了页面但解析不出来（DLsite 改版 / RJ 不存在）。
    case parseFailed(rj: String)
    /// 页面里的作品 ID 与请求的不符（作品下架/改名，重定向到别的页面）。
    case rjMismatch(requested: String, got: String)
    /// 被限速拦住了（调用方应稍后重试）。
    case rateLimited(retryAfterMs: Int)

    /// 给用户看的说明。
    ///
    /// 每种错误对应不同处置：network 查网络/代理，httpStatus 稍后重试，
    /// parseFailed 核对 RJ，rjMismatch 可能已下架或改名。
    public var message: String {
        switch self {
        case .storage(let detail): return String(format: L10n.string("保存作品缓存失败，原件未覆盖：%@"), "\(detail)")
        case .cancelled: return L10n.string("已取消获取，原有作品信息未更改。")
        case .verificationRequired: return L10n.string("站点返回了验证页面，并非没有该作品。请在浏览器中确认站点可访问后重试。")
        case .invalidURL(let url):
            return String(format: L10n.string("RJ 号或分类不合法：%@"), "\(url)")
        case .network(let detail):
            return String(format: L10n.string("网络请求失败：%@。检查网络连接，如果用代理请确认它开着。"), "\(detail)")
        case .httpStatus(403): return L10n.string("站点拒绝了请求（403）。请检查浏览器能否访问作品页及代理设置后重试。")
        case .httpStatus(404): return L10n.string("未找到该作品页（404）。请核对编号或尝试其他查找范围；作品也可能已下架。")
        case .httpStatus(429): return L10n.string("站点暂时限制了访问频率（429），请稍后重试。")
        case .httpStatus(let code):
            return String(format: L10n.string("DLsite 返回了 HTTP %@。可能是站点临时故障，稍后再试。"), "\(code)")
        case .parseFailed(let rj):
            return String(format: L10n.string("抓到了页面但解析不出来（%@）。可能这个 RJ 不存在，或 DLsite 改了页面结构。"), "\(rj)")
        case .rjMismatch(let requested, let got):
            return String(format: L10n.string("请求的是 %@，但页面里是 %@。作品可能已下架或改了 ID。"), "\(requested)", "\(got)")
        case .rateLimited(let ms):
            return String(format: L10n.string("请求太频繁，请等 %@ 秒后再试。"), "\(max(1, (ms + 999) / 1000))")
        }
    }
}

// MARK: - 缓存记录

/// 缓存文件的内容（`<dataDir>/dlsite/<RJ>.json`）。
public struct CachedWork: Sendable, Codable {
    public let work: DlsiteWork
    /// 缓存写入时刻（Unix 秒）。
    public let cachedAt: TimeInterval
    public let formatVersion: Int

    public init(work: DlsiteWork, cachedAt: TimeInterval) {
        self.work = work
        self.cachedAt = cachedAt
        self.formatVersion = 2
    }
}

extension CachedWork {
    /// 磁盘格式的键。
    ///
    /// 必须定义在 `CachedWork` 的 extension 内部：手写 Codable 要求 `CodingKeys`
    /// 与类型在同一处声明。
    enum CodingKeys: String, CodingKey, CaseIterable {
        case rj, title, titleSub, circle, coverUrl, workType, ageRating, description, fetchedAt
        case cachedAt, formatVersion
        case category, releaseDate, series, tags, languages, sampleImageURLs, creators, voiceActors, supportedSystems
        case source, externalID, sourceURLs, metadataLanguage, requestedLanguage, fieldEvidence
    }

    // 手写 Codable 而非合成：新增字段时不会静默改变磁盘格式。
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(work.externalID, forKey: .externalID)
        try c.encodeIfPresent(work.source, forKey: .source)
        try c.encode(work.sourceURLs, forKey: .sourceURLs)
        try c.encodeIfPresent(work.metadataLanguage, forKey: .metadataLanguage)
        try c.encodeIfPresent(work.requestedLanguage, forKey: .requestedLanguage)
        try c.encode(work.fieldEvidence, forKey: .fieldEvidence)
        try c.encode(work.rj, forKey: .rj)
        try c.encodeIfPresent(work.title, forKey: .title)
        try c.encodeIfPresent(work.titleSub, forKey: .titleSub)
        try c.encodeIfPresent(work.circle, forKey: .circle)
        try c.encodeIfPresent(work.coverUrl, forKey: .coverUrl)
        try c.encodeIfPresent(work.workType, forKey: .workType)
        try c.encodeIfPresent(work.ageRating, forKey: .ageRating)
        try c.encodeIfPresent(work.description, forKey: .description)
        try c.encode(work.fetchedAt, forKey: .fetchedAt)
        try c.encodeIfPresent(work.category, forKey: .category)
        try c.encodeIfPresent(work.releaseDate, forKey: .releaseDate)
        try c.encodeIfPresent(work.series, forKey: .series)
        try c.encode(work.tags, forKey: .tags)
        try c.encode(work.languages, forKey: .languages)
        try c.encode(work.sampleImageURLs, forKey: .sampleImageURLs)
        try c.encode(work.creators, forKey: .creators)
        try c.encode(work.voiceActors, forKey: .voiceActors)
        try c.encodeIfPresent(work.supportedSystems, forKey: .supportedSystems)
        try c.encode(cachedAt, forKey: .cachedAt)
        try c.encode(formatVersion, forKey: .formatVersion)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rj = try c.decode(String.self, forKey: .rj)
        var work = DlsiteWork(
            rj: rj,
            title: try c.decodeIfPresent(String.self, forKey: .title),
            titleSub: try c.decodeIfPresent(String.self, forKey: .titleSub),
            circle: try c.decodeIfPresent(String.self, forKey: .circle),
            coverUrl: try c.decodeIfPresent(String.self, forKey: .coverUrl),
            workType: try c.decodeIfPresent(String.self, forKey: .workType),
            ageRating: try c.decodeIfPresent(String.self, forKey: .ageRating),
            description: try c.decodeIfPresent(String.self, forKey: .description),
            fetchedAt: try c.decode(String.self, forKey: .fetchedAt),
            category: try c.decodeIfPresent(String.self, forKey: .category),
            releaseDate: try c.decodeIfPresent(String.self, forKey: .releaseDate),
            series: try c.decodeIfPresent(String.self, forKey: .series),
            tags: try c.decodeIfPresent([String].self, forKey: .tags) ?? [],
            languages: try c.decodeIfPresent([String].self, forKey: .languages) ?? [],
            sampleImageURLs: try c.decodeIfPresent([String].self, forKey: .sampleImageURLs) ?? [],
            creators: try c.decodeIfPresent([String].self, forKey: .creators) ?? [],
            voiceActors: try c.decodeIfPresent([String].self, forKey: .voiceActors) ?? [],
            supportedSystems: try c.decodeIfPresent(String.self, forKey: .supportedSystems))
        work.externalID = try c.decodeIfPresent(String.self, forKey: .externalID)
        work.source = try c.decodeIfPresent(String.self, forKey: .source)
        work.sourceURLs = try c.decodeIfPresent([String].self, forKey: .sourceURLs) ?? []
        work.metadataLanguage = try c.decodeIfPresent(String.self, forKey: .metadataLanguage)
        work.requestedLanguage = try c.decodeIfPresent(String.self, forKey: .requestedLanguage)
        work.fieldEvidence = try c.decodeIfPresent([String: String].self, forKey: .fieldEvidence) ?? [:]
        self.work = work
        self.formatVersion = try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? 1
        // `cachedAt` 缺失时按 0 处理，视为已过期并重抓。
        self.cachedAt = try c.decodeIfPresent(TimeInterval.self, forKey: .cachedAt) ?? 0
    }
}
