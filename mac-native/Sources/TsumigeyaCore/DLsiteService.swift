// DLsite 抓取服务：限速 + 缓存 + 错误分类，接上 `DLsiteParser`（纯解析）与 `DLsiteTransport`（纯网络）。
// 三件事：两次请求之间至少 `minIntervalMs`（默认 800ms）；TTL 内直接用缓存不打网络；
// 错误不抛，返回结构化结果，让 UI 能按类型说不同的话。
import Foundation

public actor DLsiteService {

    private let dataDir: String
    private let transport: DLsiteTransport
    /// 最小请求间隔（毫秒）。测试传 0，生产用 800。
    private let minIntervalMs: Int
    /// 单次请求超时（秒）。
    private let timeoutSeconds: TimeInterval
    /// 缓存有效期（秒）。默认 7 天。
    private let cacheTTL: TimeInterval
    /// 时间源（测试可注入）。
    private let now: @Sendable () -> TimeInterval

    private var lastRequestStart: ContinuousClock.Instant?

    private struct SearchCacheKey: Hashable {
        let keyword: String
        let extraKeywords: [String]
        let category: String?
        let preferred: MetadataLanguage?
        let fallback: MetadataLanguage?
    }
    private var searchCache: [SearchCacheKey: (report: SearchReport, cachedAt: TimeInterval)] = [:]
    private let searchCacheTTL: TimeInterval = 300

    public init(
        dataDir: String,
        transport: DLsiteTransport = DLsiteURLTransport(),
        minIntervalMs: Int = 800,
        timeoutSeconds: TimeInterval = 15,
        cacheTTL: TimeInterval = 7 * 24 * 3600,
        now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }
    ) {
        self.dataDir = dataDir
        self.transport = transport
        self.minIntervalMs = minIntervalMs
        self.timeoutSeconds = timeoutSeconds
        self.cacheTTL = cacheTTL
        self.now = now
    }

    // MARK: - 缓存路径

    /// `<dataDir>/dlsite/<RJ>.json`
    public nonisolated func cachePath(rj: String, language: MetadataLanguage? = nil) -> String {
        // 注意：String 没有 appendingPathComponent（那是 NSString 的方法）
        (((dataDir as NSString)
            .appendingPathComponent(language.map { "dlsite/" + $0.rawValue } ?? "dlsite")) as NSString)
            .appendingPathComponent("\(rj).json")
    }

    /// 读缓存，不校验 TTL，由调用方决定。
    public func readCache(rj: String, language: MetadataLanguage? = nil) -> CachedWork? {
        let path = cachePath(rj: rj, language: language)
        guard let data = FileManager.default.contents(atPath: path),
              let cached = try? JSONDecoder().decode(CachedWork.self, from: data) else {
            return nil
        }
        return cached
    }

    /// 保留未知缓存字段；损坏原件和备份失败都停止写入。
    @discardableResult
    func writeCache(_ cached: CachedWork) -> String? {
        let url = URL(fileURLWithPath: cachePath(rj: cached.work.rj, language: cached.work.requestedLanguage.flatMap(MetadataLanguage.init(rawValue:))))
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var raw: [String: JSONValue] = [:]
            if FileManager.default.fileExists(atPath: url.path) {
                raw = try JSONDecoder().decode([String: JSONValue].self, from: Data(contentsOf: url))
            }
            let encoded = try JSONDecoder().decode([String: JSONValue].self, from: JSONEncoder().encode(cached))
            for key in CachedWork.CodingKeys.allCases { raw.removeValue(forKey: key.rawValue) }
            raw.merge(encoded) { _, new in new }
            return JSONStore.save(raw, to: url)
        } catch { return error.localizedDescription }
    }

    /// 缓存是否还在有效期内。
    func isCacheFresh(_ cached: CachedWork) -> Bool {
        guard cached.formatVersion >= 2 else { return false }
        let age = now() - cached.cachedAt
        // 未来时间戳当过期（时钟回拨或用户改了系统时间）。
        guard age >= 0 else { return false }
        return age < cacheTTL
    }

    // MARK: - 抓取

    /// 抓一部作品的元数据。`category` 是 DLsite 的分类（`maniax` = R18 / `home` = 一般向），
    /// `refresh` 为真时忽略缓存 TTL。失败返回结构化错误，不抛异常。
    public func fetchWork(
        rj rawRJ: String, category: String = "maniax", refresh: Bool = false, language: MetadataLanguage? = nil
    ) async -> Result<DlsiteWork, DLsiteError> {

        guard ["maniax", "home", "pro"].contains(category) else { return .failure(.invalidURL(category)) }
        // ① 规范化 RJ
        guard let rj = RJNumber.normalize(rawRJ) else {
            return .failure(.invalidURL(rawRJ))
        }

        // ② 缓存命中（非 refresh 时）
        if !refresh, let cached = readCache(rj: rj, language: language), cached.work.rj == rj, cached.work.requestedLanguage == language?.rawValue, isCacheFresh(cached) {
            return .success(cached.work)
        }

        // ③ 限速
        do { try await waitForRequestSlot() }
        catch { return .failure(.cancelled) }

        let url = Self.pageURL(category: category, rj: rj, language: language)

        let response: (status: Int, body: String)
        do {
            response = try await transport.fetch(url: url, timeout: timeoutSeconds)
        } catch {
            return .failure(Task.isCancelled ? .cancelled : .network(error.localizedDescription))
        }

        guard !Task.isCancelled else { return .failure(.cancelled) }
        guard response.status == 200 else {
            return .failure(.httpStatus(response.status))
        }

        if Self.isVerificationPage(response.body) { return .failure(.verificationRequired) }
        // ⑤ 解析
        guard var work = DLsiteParser.parseWork(
            from: response.body, rj: rj, fetchedAt: ISO8601.now()) else {
            return .failure(.parseFailed(rj: rj))
        }

        // RJ 必须对得上。`parseWork` 只在 JSON 里校验；页面连 JSON 都没有（纯 meta 兜底成功）时那条会跳过，
        // 所以这里再确认一次 —— 拿到错作品的元数据比拿不到更糟。
        guard work.rj == rj else {
            return .failure(.rjMismatch(requested: rj, got: work.rj))
        }

        work.requestedLanguage = language?.rawValue
        work.metadataLanguage = MetadataLanguage.detect(response.body)?.rawValue
        work.category = work.category ?? category
        // 缓存独立于游戏信息，但不能覆盖损坏原件或绕过备份失败。
        if let error = writeCache(CachedWork(work: work, cachedAt: now())) {
            return .failure(.storage(error))
        }
        return .success(work)
    }

    /// 按名字搜索作品。只返回候选列表，绝不自动选：实测搜 `Karryn` 返回正片 + 3 个 DLC，
    /// 首条碰巧对，别的关键词常不是。空列表表示真没搜到，与失败返回的错误是两件事。
    public func search(
        keyword: String, category: String = "maniax", language: MetadataLanguage? = nil
    ) async -> Result<[DLsiteSearch.Hit], DLsiteError> {

        guard let url = DLsiteSearch.searchURL(
            keyword: keyword, category: category, language: language) else {
            return .failure(.invalidURL(keyword))
        }

        do { try await waitForRequestSlot() }
        catch { return .failure(.cancelled) }
        let response: (status: Int, body: String)
        do {
            response = try await transport.fetch(url: url, timeout: timeoutSeconds)
        } catch {
            return .failure(Task.isCancelled ? .cancelled : .network(error.localizedDescription))
        }

        guard response.status == 200 else {
            return .failure(.httpStatus(response.status))
        }

        if Self.isVerificationPage(response.body) { return .failure(.verificationRequired) }
        // 必须确认是结果页：搜不到时 DLsite 返回普通页面，直接解析会得到空列表。
        guard DLsiteSearch.isResultPage(response.body) else {
            return .failure(.parseFailed(rj: String(format: L10n.string("搜索：%@"), "\(keyword)")))
        }

        let hits = DLsiteSearch.parse(response.body).map {
            DLsiteSearch.Hit(rj: $0.rj, title: $0.title, circle: $0.circle,
                             coverUrl: $0.coverUrl, order: $0.order, category: category)
        }
        // 结果页成立但解析出 0 条，是真的没搜到，不是错误。
        return .success(hits)
    }

    /// 等待后重新检查实际发起时刻，防止 actor 重入或系统调度延迟让请求挤在一起。
    private func waitForRequestSlot() async throws {
        try Task.checkCancellation()
        while let previous = lastRequestStart {
            let remaining = previous.advanced(by: .milliseconds(minIntervalMs)) - .now
            if remaining <= .zero { break }
            try await Task.sleep(for: remaining)
            try Task.checkCancellation()
        }
        lastRequestStart = .now
    }

    public func fetchResolved(rj: String, category: String? = nil, refresh: Bool = false, preference: MetadataLanguagePreference? = nil) async -> Result<DlsiteWork, DLsiteError> {
        let normalized = RJNumber.normalize(rj) ?? rj
        let categories = category.map { [$0] } ?? RJNumber.preferredCategories(for: normalized)
        var last: DLsiteError = .parseFailed(rj: rj)

        // 第一轮先用优先语言扫过各分区，避免 404 分区重复打回退语言。
        for cat in categories {
            let result = await fetchWork(rj: normalized, category: cat, refresh: refresh, language: preference?.preferred)
            switch result {
            case .success(var work):
                // 页面缺少目标语言时只在同一个编号内回退，绝不自动换到翻译版商品。
                if let preference, let actualLanguage = work.metadataLanguage, actualLanguage != preference.preferred.rawValue,
                   let fallback = preference.fallback, fallback != preference.preferred {
                    let fallbackResult = await fetchWork(rj: normalized, category: cat, refresh: refresh, language: fallback)
                    if case .success(let fallbackWork) = fallbackResult { work = fallbackWork }
                    if case .failure(.cancelled) = fallbackResult { return .failure(.cancelled) }
                }
                work.category = work.category ?? cat
                return .success(work)
            case .failure(let error):
                last = error
                switch error {
                case .httpStatus(404), .parseFailed:
                    continue
                default:
                    return .failure(error)
                }
            }
        }

        // 所有分区优先语言均 404/解析失败后，才按回退语言再试一次。
        if let preference, let fallback = preference.fallback, fallback != preference.preferred {
            for cat in categories {
                let fallbackResult = await fetchWork(rj: normalized, category: cat, refresh: refresh, language: fallback)
                switch fallbackResult {
                case .success(var work):
                    work.category = work.category ?? cat
                    return .success(work)
                case .failure(let error):
                    last = error
                    switch error {
                    case .httpStatus(404), .parseFailed: continue
                    default: return .failure(error)
                    }
                }
            }
        }
        return .failure(last)
    }

    public struct SearchReport: Sendable, Equatable {
        public let hits: [DLsiteSearch.Hit]
        public let warnings: [String]
        public let keywordsTried: [String]
    }

    public func searchAll(keyword: String, category: String? = nil) async -> Result<[DLsiteSearch.Hit], DLsiteError> {
        await searchReport(keyword: keyword, category: category).map(\.hits)
    }

    /// 保持页面顺序，跨分类按编号去重；部分分类失败不能丢掉已找到的候选。
    public func searchReport(keyword: String, category: String? = nil, preference: MetadataLanguagePreference? = nil, extraKeywords: [String] = []) async -> Result<SearchReport, DLsiteError> {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedExtras = DLsitePageData.unique(extraKeywords.map(DlsiteLookup.searchKeyword(from:)))
        let cacheKey = SearchCacheKey(
            keyword: trimmed,
            extraKeywords: cleanedExtras,
            category: category,
            preferred: preference?.preferred,
            fallback: preference?.fallback
        )
        let current = now()
        if let cached = searchCache[cacheKey], current >= cached.cachedAt, current - cached.cachedAt < searchCacheTTL {
            return .success(cached.report)
        }

        let categories = category.map { [$0] } ?? ["maniax", "home"]
        let variants = Array(DLsitePageData.unique(DlsiteLookup.keywordVariants(trimmed) + cleanedExtras).prefix(4))
        var tried: [String] = []

        func runSearch(variant: String, targetCategories: [String], language: MetadataLanguage?) async -> Result<([DLsiteSearch.Hit], [String]), DLsiteError> {
            var hits: [DLsiteSearch.Hit] = []
            var warnings: [String] = []
            var firstError: DLsiteError?
            var seen: Set<String> = []
            for cat in targetCategories {
                let result = await search(keyword: variant, category: cat, language: language)
                switch result {
                case .success(let found):
                    hits += found.filter { seen.insert($0.rj).inserted }
                case .failure(.cancelled):
                    return .failure(.cancelled)
                case .failure(let error):
                    firstError = firstError ?? error
                    let scope = cat == "home" ? L10n.string("一般向") : (cat == "pro" ? L10n.string("商业作品") : L10n.string("成人向同人"))
                    warnings.append(String(format: L10n.string("%@未完成：%@"), "\(scope)", "\(error.message)"))
                }
            }
            if !hits.isEmpty { return .success((hits, warnings)) }
            if let firstError { return .failure(firstError) }
            return .success(([], warnings))
        }

        func cacheAndReturn(_ report: SearchReport) -> Result<SearchReport, DLsiteError> {
            if searchCache.count >= 64 { searchCache.removeAll() }
            searchCache[cacheKey] = (report, now())
            return .success(report)
        }

        // 第一轮：优先语言逐词搜索主力分区，命中即返回。
        for variant in variants {
            tried.append(variant)
            switch await runSearch(variant: variant, targetCategories: categories, language: preference?.preferred) {
            case .success(let (hits, warnings)):
                if !hits.isEmpty {
                    return cacheAndReturn(SearchReport(hits: hits, warnings: warnings, keywordsTried: tried))
                }
            case .failure(let error):
                // 网络或验证错误不是空结果，不能触发名称回退而掩盖故障。
                return .failure(error)
            }
        }

        // 第二轮：未指定分区且主力分区全空时，补查一次商业作品区 `pro`。
        let primaryClean = variants.last ?? variants.first
        if category == nil, let primaryClean {
            switch await runSearch(variant: primaryClean, targetCategories: ["pro"], language: preference?.preferred) {
            case .success(let (hits, warnings)):
                if !hits.isEmpty {
                    return cacheAndReturn(SearchReport(hits: hits, warnings: warnings, keywordsTried: tried))
                }
            case .failure(.cancelled):
                return .failure(.cancelled)
            case .failure:
                break
            }
        }

        // 第三轮：仍无结果且启用了回退语言时，仅对最干净的关键词查一次回退语言，避免组合爆炸。
        if let primaryClean, let preference, let fallback = preference.fallback, fallback != preference.preferred {
            let fallbackCategories = category.map { [$0] } ?? ["maniax", "home"]
            switch await runSearch(variant: primaryClean, targetCategories: fallbackCategories, language: fallback) {
            case .success(let (hits, warnings)):
                if !hits.isEmpty {
                    return cacheAndReturn(SearchReport(hits: hits, warnings: warnings, keywordsTried: tried))
                }
            case .failure(let error):
                return .failure(error)
            }
        }

        return cacheAndReturn(SearchReport(hits: [], warnings: [], keywordsTried: tried))
    }

    private static func isVerificationPage(_ html: String) -> Bool {
        let title = DLsiteSearch.extractTitle(html)?.lowercased() ?? ""
        return title.contains("just a moment") || title.contains("captcha") || title.contains(L10n.string("年齢確認"))
    }

    /// 页面 URL（唯一有效的格式）：`https://www.dlsite.com/{category}/work/=/product_id/{RJ}.html`。
    public nonisolated static func pageURL(category: String, rj: String, language: MetadataLanguage? = nil) -> String {
        "https://www.dlsite.com/\(category)/work/=/product_id/\(rj).html" + (language.map { "?locale=" + $0.rawValue } ?? "")
    }
}

// MARK: - 时间格式化

enum ISO8601 {
    static func now() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: Date())
    }
}
