// 注入传输验证限速、缓存和错误分类，不调用真实网络。
import Foundation
import Testing

@testable import TsumigeyaCore

/// 假传输：记录请求次数、可配置返回。
actor FakeTransport: DLsiteTransport {
    private(set) var requestCount = 0
    private(set) var requestedURLs: [String] = []
    /// 每次请求真正开始的时刻。限速要量的是请求间隔，不是调用方看到的耗时（后者混入写缓存与解析的抖动，慢机器上会得出错误判据）。
    private(set) var requestStarts: [ContinuousClock.Instant] = []
    private let status: Int
    private let body: String
    private let shouldThrow: Bool

    init(status: Int = 200, body: String = "", shouldThrow: Bool = false) {
        self.status = status
        self.body = body
        self.shouldThrow = shouldThrow
    }

    func fetch(url: String, timeout: TimeInterval) async throws -> (status: Int, body: String) {
        requestCount += 1
        requestedURLs.append(url)
        requestStarts.append(.now)
        if shouldThrow {
            throw DLsiteError.network("模拟网络失败")
        }
        return (status, body)
    }
}

@Suite("DLsite 抓取服务")
struct DLsiteServiceTests {

    /// 造一个唯一的临时数据目录。
    /// 不能用固定路径：Swift Testing 默认并行执行，同一批测试共享固定目录会互相覆盖缓存，表现是随机几条失败。
    func makeDataDir() -> String {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dlsite-svc-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.path
    }

    /// 一个最小的有效页面（能解析出 RJ 与标题）。
    func validPage(rj: String = "RJ294126") -> String {
        let json = "{\"detail\":[{\"id\":\"" + rj + "\",\"name\":\"测试作品\","
            + "\"work_type\":\"SOU\",\"category\":\"maniax\","
            + "\"image_main\":\"//img.dlsite.jp/a.jpg\"}],"
            + "\"impression\":[],\"time\":0.01}"
        return "<html><head>"
            + "<meta property=\"og:title\" content=\"测试作品 [社团] | DLsite\">"
            + "<meta property=\"og:image\" content=\"https://img.dlsite.jp/a.jpg\">"
            + "</head><body><script>var contents = " + json + "</script></body></html>"
    }

    @Test("限速自动等待后成功，不要求用户重试")
    func rateLimit() async throws {
        let dataDir = makeDataDir()
        defer { try? FileManager.default.removeItem(atPath: dataDir) }
        let fake = FakeTransport(body: validPage())
        let service = DLsiteService(dataDir: dataDir, transport: fake, minIntervalMs: 800)
        _ = await service.fetchWork(rj: "RJ294126", refresh: true)
        let second = await service.fetchWork(rj: "RJ294126", refresh: true)
        guard case .success = second else { Issue.record("等待后应成功"); return }
        #expect(await fake.requestCount == 2)
        // 判据是两次请求真正开始的间隔：调用返回耗时里混着首次写缓存与解析的抖动，慢一轮会被误判成没有限速。
        let starts = await fake.requestStarts
        let gap = try #require(starts.count == 2 ? starts[0].duration(to: starts[1]) : nil)
        #expect(gap >= .milliseconds(780), "两次请求间隔 \(gap)，低于 800ms 下限")
    }

    @Test("取消排队不发请求")
    func rateLimitCancellation() async throws {
        let dataDir = makeDataDir()
        defer { try? FileManager.default.removeItem(atPath: dataDir) }
        let fake = FakeTransport(body: validPage())
        // 间隔拉到 60s：取消必须落在限速等待里，而窗口宽度不再取决于机器快慢
        // （50ms 的调度抖动要放大 1200 倍才可能错过等待期）。
        let service = DLsiteService(dataDir: dataDir, transport: fake, minIntervalMs: 60_000)
        _ = await service.fetchWork(rj: "RJ294126", refresh: true)
        let task = Task { await service.fetchWork(rj: "RJ294126", refresh: true) }
        try await Task.sleep(for: .milliseconds(50))
        // 先确认它确实还卡在限速里（此刻没有第二个请求），再取消——不靠计时猜时序。
        #expect(await fake.requestCount == 1)
        task.cancel()
        #expect(await task.value == .failure(.cancelled))
        #expect(await fake.requestCount == 1)
    }

    /// 缓存命中时不打网络。
    @Test("缓存命中")
    func cacheHit() async throws {
        let dataDir = makeDataDir()
        defer { try? FileManager.default.removeItem(atPath: dataDir) }

        let fake = FakeTransport(body: validPage())
        let service = DLsiteService(
            dataDir: dataDir, transport: fake,
            minIntervalMs: 0,
            now: { 1000.0 })

        let first = await service.fetchWork(rj: "RJ294126")
        guard case .success = first else {
            Issue.record("第一次应该成功")
            return
        }
        let second = await service.fetchWork(rj: "RJ294126")
        guard case .success = second else {
            Issue.record("第二次应该成功（缓存）")
            return
        }

        let count = await fake.requestCount
        #expect(count == 1, "第二次该走缓存，不该再请求")
    }

    /// refresh 忽略缓存。
    @Test("refresh 忽略缓存")
    func refreshBypassesCache() async throws {
        let dataDir = makeDataDir()
        defer { try? FileManager.default.removeItem(atPath: dataDir) }

        let fake = FakeTransport(body: validPage())
        let service = DLsiteService(
            dataDir: dataDir, transport: fake, minIntervalMs: 0, now: { 1000.0 })

        _ = await service.fetchWork(rj: "RJ294126")
        _ = await service.fetchWork(rj: "RJ294126", refresh: true)

        let count = await fake.requestCount
        #expect(count == 2, "refresh 应该绕过缓存")
    }

    /// 缓存过期后重新抓。
    @Test("缓存过期")
    func cacheExpiry() async throws {
        let dataDir = makeDataDir()
        defer { try? FileManager.default.removeItem(atPath: dataDir) }

        let clock = MutableClock(start: 1000)
        let fake = FakeTransport(body: validPage())
        let service = DLsiteService(
            dataDir: dataDir, transport: fake, minIntervalMs: 0,
            cacheTTL: 7 * 24 * 3600,
            now: { clock.now() })

        _ = await service.fetchWork(rj: "RJ294126")
        clock.advance(by: 8 * 24 * 3600)
        _ = await service.fetchWork(rj: "RJ294126")

        let count = await fake.requestCount
        #expect(count == 2, "缓存过期后应该重抓")
    }

    /// HTTP 非 200 → 结构化错误。
    @Test("HTTP 错误")
    func httpError() async throws {
        let dataDir = makeDataDir()
        defer { try? FileManager.default.removeItem(atPath: dataDir) }

        let fake = FakeTransport(status: 503, body: "Service Unavailable")
        let service = DLsiteService(
            dataDir: dataDir, transport: fake, minIntervalMs: 0, now: { 1000.0 })

        let result = await service.fetchWork(rj: "RJ294126", refresh: true)
        guard case .failure(.httpStatus(503)) = result else {
            Issue.record("应该是 httpStatus(503)")
            return
        }
    }

    /// 网络失败 → 结构化错误。
    @Test("网络失败")
    func networkError() async throws {
        let dataDir = makeDataDir()
        defer { try? FileManager.default.removeItem(atPath: dataDir) }

        let fake = FakeTransport(shouldThrow: true)
        let service = DLsiteService(
            dataDir: dataDir, transport: fake, minIntervalMs: 0, now: { 1000.0 })

        let result = await service.fetchWork(rj: "RJ294126", refresh: true)
        guard case .failure(.network) = result else {
            Issue.record("应该是 network 错误")
            return
        }
    }

    /// 解析失败 → 结构化错误。
    @Test("解析失败")
    func parseError() async throws {
        let dataDir = makeDataDir()
        defer { try? FileManager.default.removeItem(atPath: dataDir) }

        let fake = FakeTransport(body: "<html><body>什么都没有</body></html>")
        let service = DLsiteService(
            dataDir: dataDir, transport: fake, minIntervalMs: 0, now: { 1000.0 })

        let result = await service.fetchWork(rj: "RJ294126", refresh: true)
        guard case .failure(.parseFailed) = result else {
            Issue.record("应该是 parseFailed")
            return
        }
    }

    /// RJ 不匹配时绝不能返回 success（会拿到别的作品的封面）。
    @Test("RJ 不匹配")
    func rjMismatch() async throws {
        let dataDir = makeDataDir()
        defer { try? FileManager.default.removeItem(atPath: dataDir) }

        let fake = FakeTransport(body: validPage(rj: "RJ999999"))
        let service = DLsiteService(
            dataDir: dataDir, transport: fake, minIntervalMs: 0, now: { 1000.0 })

        let result = await service.fetchWork(rj: "RJ294126", refresh: true)
        if case .success = result {
            Issue.record("RJ 不匹配时绝不能返回 success")
        }
    }

    /// URL 构造。
    @Test("页面 URL")
    func pageURL() {
        let url = DLsiteService.pageURL(category: "maniax", rj: "RJ294126")
        #expect(url == "https://www.dlsite.com/maniax/work/=/product_id/RJ294126.html")
    }

    /// 非法 RJ → invalidURL（不崩、不发请求）。
    @Test("非法 RJ")
    func invalidRJ() async throws {
        let dataDir = makeDataDir()
        defer { try? FileManager.default.removeItem(atPath: dataDir) }

        let fake = FakeTransport(body: validPage())
        let service = DLsiteService(
            dataDir: dataDir, transport: fake, minIntervalMs: 0, now: { 1000.0 })

        let result = await service.fetchWork(rj: "不是RJ", refresh: true)
        guard case .failure(.invalidURL) = result else {
            Issue.record("应该是 invalidURL")
            return
        }
        let count = await fake.requestCount
        #expect(count == 0, "非法 RJ 不该发请求")
    }

    /// 每种错误的文案必须不同（用户要做的动作不同）。
    @Test("错误文案各不相同")
    func errorMessagesDiffer() {
        let messages = [
            DLsiteError.network("x").message,
            DLsiteError.httpStatus(503).message,
            DLsiteError.parseFailed(rj: "RJ294126").message,
            DLsiteError.rjMismatch(requested: "A", got: "B").message,
            DLsiteError.rateLimited(retryAfterMs: 500).message,
        ]
        #expect(Set(messages).count == messages.count, "每种错误要有不同的说明")
    }

    @Test("跨分区抓取先用优先语言扫完分区，404 不重复回退语言")
    func fetchResolvedSkipsFallbackOn404Category() async throws {
        let dataDir = makeDataDir()
        defer { try? FileManager.default.removeItem(atPath: dataDir) }

        actor CategoryTransport: DLsiteTransport {
            var urls: [String] = []
            func fetch(url: String, timeout: TimeInterval) async throws -> (status: Int, body: String) {
                urls.append(url)
                if url.contains("/home/") {
                    return (200, #"<html lang="zh-CN"><script type="application/ld+json">{"@type":"Product","sku":"RJ118525","name":"全年龄作品"}</script></html>"#)
                }
                return (404, "")
            }
        }

        let transport = CategoryTransport()
        let service = DLsiteService(dataDir: dataDir, transport: transport, minIntervalMs: 0)
        let work = try await service.fetchResolved(
            rj: "RJ118525",
            preference: .init(preferred: .simplifiedChinese, fallback: .japanese)
        ).get()
        #expect(work.category == "home")
        let urls = await transport.urls
        #expect(urls.count == 2)
        #expect(urls[0].contains("/maniax/"))
        #expect(urls[1].contains("/home/"))
    }

    @Test("搜索结果短期内命中内存缓存不重复请求")
    func searchCacheHits() async throws {
        let dataDir = makeDataDir()
        defer { try? FileManager.default.removeItem(atPath: dataDir) }

        let searchHTML = #"<title>検索結果</title><div data-list_item_product_id="RJ331590"><dd class="work_name"><a title="Karryn">Karryn</a></dd></div>"#
        let fake = FakeTransport(body: searchHTML)
        let service = DLsiteService(dataDir: dataDir, transport: fake, minIntervalMs: 0, now: { 1000.0 })

        let first = try await service.searchReport(keyword: "Karryn", category: "maniax").get()
        let second = try await service.searchReport(keyword: "Karryn", category: "maniax").get()
        #expect(first.hits.count == 1)
        #expect(second == first)
        #expect(await fake.requestCount == 1)
    }
}

// MARK: - 可变时钟

/// 可变时钟（缓存过期测试用）。
///
/// 用带锁的类而不是 `var` 捕获：`now` 是 `@Sendable () -> TimeInterval`。
final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TimeInterval

    init(start: TimeInterval) { self.value = start }

    func now() -> TimeInterval {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func advance(by seconds: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        value += seconds
    }
}
