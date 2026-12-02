import CoreGraphics
import ImageIO
import CryptoKit
import Dispatch
import Foundation
import Network
import Testing
@testable import TsumigeyaApp

private actor ArtworkFetchCounter {
    private(set) var count = 0
    @discardableResult func increment() -> Int { count += 1; return count }
}

/// 极小的 keep-alive HTTP 服务器：只为量「几次请求用掉了几条 TCP 连接」。
///
/// 连接复用没法靠计时断言（快慢都在同一数量级），但**连接条数是确定的**：
/// 共享会话时同一连接连发多个请求，每次新建会话则每个请求各占一条。
private final class KeepAliveHTTPServer: @unchecked Sendable {
    private let listener: NWListener
    private let body: Data
    private let lock = NSLock()
    private var connections = 0
    private var live: [NWConnection] = []

    init(body: Data) throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        self.listener = try NWListener(using: parameters)
        self.body = body
    }

    var port: UInt16 { listener.port?.rawValue ?? 0 }

    /// 服务器接受过的 TCP 连接总数。
    var connectionCount: Int {
        lock.lock(); defer { lock.unlock() }
        return connections
    }

    func start() throws {
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed: ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.lock.lock(); self.connections += 1; self.lock.unlock()
            self.live.append(connection)
            connection.start(queue: .global())
            self.receive(on: connection, buffer: Data())
        }
        listener.start(queue: .global())
        guard ready.wait(timeout: .now() + 5) == .success else { throw URLError(.timedOut) }
    }

    func stop() {
        live.forEach { $0.cancel() }
        listener.cancel()
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] chunk, _, isDone, error in
            guard let self, error == nil, !isDone else { return }
            var buffer = buffer
            if let chunk { buffer.append(chunk) }
            while let range = buffer.range(of: Data("\r\n\r\n".utf8)) {
                buffer.removeSubrange(buffer.startIndex..<range.upperBound)
                let header = "HTTP/1.1 200 OK\r\nContent-Type: image/png\r\n"
                    + "Content-Length: \(self.body.count)\r\nConnection: keep-alive\r\n\r\n"
                var response = Data(header.utf8)
                response.append(self.body)
                connection.send(content: response, completion: .contentProcessed { _ in })
            }
            self.receive(on: connection, buffer: buffer)
        }
    }
}

private final class CountingStream: AsyncSequence, @unchecked Sendable {
    typealias Element = UInt8
    private let data: Data
    private let lock = NSLock()
    private var count = 0

    init(_ data: Data) { self.data = data }

    var consumed: Int {
        lock.lock(); defer { lock.unlock() }
        return count
    }

    struct Iterator: AsyncIteratorProtocol {
        let stream: CountingStream
        var index: Int = 0
        mutating func next() async throws -> UInt8? {
            guard index < stream.data.count else { return nil }
            let byte = stream.data[stream.data.startIndex + index]
            index += 1
            stream.bump()
            return byte
        }
    }

    private func bump() {
        lock.lock(); count += 1; lock.unlock()
    }

    func makeAsyncIterator() -> Iterator { Iterator(stream: self) }
}

/// 下载闸门：让测试等到「请求真的开始」之后再决定取消或放行，而不是赌固定的 sleep 时长。
///
/// 用 `CheckedContinuation` 而不是轮询，等待本身不消耗 CPU，也不会因为 CI 卡顿而错过窗口。
private actor ArtworkFetchGate {
    private var started = 0
    private var released = false
    private var startedWaiters: [CheckedContinuation<Void, Never>] = []
    private var pausedWaiters: [CheckedContinuation<Void, Never>] = []

    /// 下载侧调用：报告已开始，然后停在这里直到 `release()`。
    func arriveAndWait() async {
        started += 1
        let waiters = startedWaiters
        startedWaiters.removeAll()
        waiters.forEach { $0.resume() }
        guard !released else { return }
        await withCheckedContinuation { pausedWaiters.append($0) }
    }

    /// 测试侧调用：等到第 `count` 个下载真的开始。
    func waitUntilStarted(count: Int) async {
        while started < count {
            await withCheckedContinuation { startedWaiters.append($0) }
        }
    }

    /// 放行所有被闸门挡住的下载。
    func release() {
        released = true
        let waiters = pausedWaiters
        pausedWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }
}

@Suite("作品图片本地缓存")
struct ArtworkImageCacheTests {
    private let address = URL(string: "https://img.dlsite.jp/cover.jpg")!
    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADUlEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC")!

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("artwork-cache-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func largePNG(red: CGFloat) throws -> Data {
        let context = try #require(CGContext(data: nil, width: 1600, height: 900, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: red, green: 0.5, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1600, height: 900))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @Test("侧边栏、截图与详情按尺寸解码，同尺寸复用同一像素对象")
    func decodedSizesAndReuse() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let data = try largePNG(red: 1)
        let counter = ArtworkFetchCounter()
        let cache = ArtworkImageCache(directory: dir) { url in
            await counter.increment()
            return .init(statusCode: 200, finalURL: url, data: data)
        }
        let small = try await cache.image(for: address, maxPixelSize: 96)
        let medium = try await cache.image(for: address, maxPixelSize: 360)
        let large = try await cache.image(for: address, maxPixelSize: 2048)
        #expect(small.width == 96 && small.height == 54)
        #expect(medium.width == 360)
        #expect(medium.height == 202)
        #expect(large.width == 1600 && large.height == 900)
        #expect(try await cache.image(for: address, maxPixelSize: 96) === small)
        #expect(try await cache.image(for: address, maxPixelSize: 2048) === large)
        #expect(await counter.count == 1)
    }

    @Test("刷新原图后其他尺寸不能继续命中旧解码对象，失败刷新仍可读旧缓存")
    func refreshInvalidatesDecodedVariants() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let firstData = try largePNG(red: 1), nextData = try largePNG(red: 0)
        let counter = ArtworkFetchCounter()
        let cache = ArtworkImageCache(directory: dir) { url in
            let count = await counter.increment()
            if count > 2 { throw URLError(.notConnectedToInternet) }
            return .init(statusCode: 200, finalURL: url, data: count == 1 ? firstData : nextData)
        }
        let small = try await cache.image(for: address, maxPixelSize: 96)
        let large = try await cache.image(for: address, maxPixelSize: 2048)
        let refreshed = try await cache.image(for: address, maxPixelSize: 2048, refreshing: true)
        #expect(refreshed !== large)
        #expect(try await cache.image(for: address, maxPixelSize: 96) !== small)
        do {
            _ = try await cache.image(for: address, maxPixelSize: 2048, refreshing: true)
            Issue.record("离线刷新应失败")
        } catch {}
        #expect(try await cache.image(for: address, maxPixelSize: 2048) === refreshed)
        #expect(await counter.count == 3)
    }

    @Test("刷新一张封面只淘汰它自己的解码结果，其他作品的解码缓存仍然命中")
    func refreshKeepsOtherDecodedImages() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let warm = URL(string: "https://img.dlsite.jp/warm.jpg")!
        let firstData = try largePNG(red: 1), nextData = try largePNG(red: 0)
        let counter = ArtworkFetchCounter()
        let cache = ArtworkImageCache(directory: dir) { url in
            let count = await counter.increment()
            // 另一个地址永远返回同一份内容；被刷新的地址第二次换图。
            return .init(statusCode: 200, finalURL: url,
                         data: url == warm || count == 1 ? firstData : nextData)
        }
        let warmImage = try await cache.image(for: warm, maxPixelSize: 256)
        let stale = try await cache.image(for: address, maxPixelSize: 256)
        let refreshed = try await cache.image(for: address, maxPixelSize: 256, refreshing: true)
        #expect(refreshed !== stale, "刷新的地址必须重新解码")
        // 旧行为是 removeAllObjects，这里 warm 会被迫重新解码成别的对象。
        #expect(try await cache.image(for: warm, maxPixelSize: 256) === warmImage,
                "别的地址的解码结果不该被这次刷新带走")
        #expect(await counter.count == 3, "warm 不该因为别人的刷新再下载一次")
    }

    @Test("解码缓存分地址记账，刷新只清该地址的尺寸版本")
    func decodedKeyBookkeepingIsPerAddress() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ArtworkImageCache(directory: dir) { url in .init(statusCode: 200, finalURL: url, data: self.png) }
        let a = URL(string: "https://img.dlsite.jp/a.jpg")!
        let b = URL(string: "https://img.dlsite.jp/b.jpg")!
        _ = try await cache.image(for: a, maxPixelSize: 96)
        _ = try await cache.image(for: a, maxPixelSize: 512)
        let bSmall = try await cache.image(for: b, maxPixelSize: 96)
        #expect(await cache.decodedKeyCount(for: a) == 2)
        #expect(await cache.decodedKeyCount(for: b) == 1)

        // 刷新 a：只清 a 的两个尺寸版本，b 原样保留（同一对象，不是重新解码的等价物）。
        _ = try await cache.image(for: a, maxPixelSize: 96, refreshing: true)
        #expect(await cache.decodedKeyCount(for: a) == 1, "刷新后只该剩下刚解码的那一档")
        #expect(await cache.decodedKeyCount(for: b) == 1, "别的地址的键不能被牵连")
        #expect(try await cache.image(for: b, maxPixelSize: 96) === bSmall)
    }

    @Test("字节流按块并入，写入次数与块数一致而不是与字节数一致")
    func accumulateReadsInChunks() async throws {
        let payload = Data((0..<200_000).map { UInt8($0 % 251) })
        // chunkSize 刻意取得比数据小很多，逼出多次「攒满即并入」的分支。
        let gathered = try await ArtworkImageCache.accumulateWithStats(
            Self.stream(payload), expectedLength: Int64(payload.count), limit: 1 << 20, chunkSize: 4096)
        #expect(gathered.data == payload)
        // 200000 / 4096 = 48 个满块 + 1 个尾巴 = 49 次写入。
        // 逐字节 append 时这里是 200000，性能退化会立刻被这条判据抓住。
        #expect(gathered.writes == 49, "实际写入 \(gathered.writes) 次，说明没有按块并入")

        // 小于一个块的尾巴也要收全。
        let tail = Data("tail".utf8)
        let tiny = try await ArtworkImageCache.accumulateWithStats(
            Self.stream(tail), expectedLength: -1, limit: 1024, chunkSize: 4096)
        #expect(tiny.data == tail)
        #expect(tiny.writes == 1)

        // 上限仍然生效：多一个字节就抛，不会把超限内容交出去。
        await #expect(throws: URLError.self) {
            _ = try await ArtworkImageCache.accumulateWithStats(
                Self.stream(payload), expectedLength: Int64(payload.count), limit: payload.count - 1, chunkSize: 4096)
        }
        // 提前停：limit 只容得下 2 个块，第 3 个块一到就必须抛。
        // 用会计数的流来量「读了多少字节」——若上限只在最后统一判，这里会把 200000 字节全读完。
        let counted = CountingStream(payload)
        await #expect(throws: URLError.self) {
            _ = try await ArtworkImageCache.accumulateWithStats(
                counted, expectedLength: -1, limit: 8_192, chunkSize: 4_096)
        }
        let consumed = counted.consumed
        #expect(consumed <= 12_288, "超限后仍在继续读：读了 \(consumed) 字节")
    }

    @Test("多次下载复用同一条 TCP 连接，而不是每次重建会话")
    func reusesConnectionAcrossDownloads() async throws {
        let server = try KeepAliveHTTPServer(body: png)
        try server.start()
        defer { server.stop() }
        // 指向本机回环：换成真封面就要外网，判据本身和域名无关。
        let url = URL(string: "http://127.0.0.1:\(server.port)/cover.png")!
        #expect(server.connectionCount == 0)

        for _ in 1...3 {
            // 走应用真正用的那个入口，而不是显式传会话的测试副本：
            // 只有走真入口，「每次请求新建会话」才会被这条判据抓住。
            let response = try await ArtworkImageCache.fetchRemote(url)
            #expect(response.statusCode == 200)
            #expect(response.data == png)
        }
        // 判据：三次请求共用一条连接。旧行为每次 invalidateAndCancel，这里会是 3。
        #expect(server.connectionCount == 1,
                "三次请求用了 \(server.connectionCount) 条连接，会话没有被复用")
    }

    @Test("会话上的重定向守卫在共享之后仍然拦截白名单外的地址")
    func sharedSessionKeepsRedirectGuard() {
        // 共享会话不能把白名单一起换掉：守卫必须仍挂在会话上，且判定规则不变。
        #expect(ArtworkImageCache.allowsRedirect(to: URL(string: "https://img.dlsite.jp/next.jpg")!))
        #expect(!ArtworkImageCache.allowsRedirect(to: URL(string: "https://example.com/next.jpg")!))
        #expect(!ArtworkImageCache.allowsRedirect(to: URL(string: "http://img.dlsite.jp/next.jpg")!))
    }

    /// 等到条件成立，或在 5 秒后判定为失败。
    ///
    /// 这是「等一个必然发生的事件」，不是「赌延迟够不够」：事件本身由闸门保证会发生，
    /// 逾期只可能意味着实现坏了，那时应当红。
    private func waitUntil(
        _ what: String, timeout: Duration = .seconds(5), _ condition: () async -> Bool
    ) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("等待超时：\(what)")
    }

    /// 把 `Data` 包成一串单字节 `AsyncSequence`，模拟 `URLSession.AsyncBytes` 的交付形态。
    private static func stream(_ data: Data) -> AsyncStream<UInt8> {
        AsyncStream { continuation in
            for byte in data { continuation.yield(byte) }
            continuation.finish()
        }
    }

    @Test("首次下载原子落盘，同实例后续读取使用内存缓存")
    func writesAndUsesMemory() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let counter = ArtworkFetchCounter()
        let cache = ArtworkImageCache(directory: dir) { url in
            await counter.increment()
            return .init(statusCode: 200, finalURL: url, data: self.png)
        }
        #expect(try await cache.imageData(for: address) == png)
        #expect(try await cache.imageData(for: address) == png)
        #expect(await counter.count == 1)
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey])
        #expect(files.count == 1)
        #expect(try Data(contentsOf: files[0]) == png)
    }

    @Test("新缓存实例优先命中磁盘，不再请求网络")
    func readsFromDisk() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let first = ArtworkImageCache(directory: dir) { url in .init(statusCode: 200, finalURL: url, data: self.png) }
        _ = try await first.imageData(for: address)
        let counter = ArtworkFetchCounter()
        let second = ArtworkImageCache(directory: dir) { url in
            await counter.increment()
            return .init(statusCode: 200, finalURL: url, data: self.png)
        }
        #expect(try await second.imageData(for: address) == png)
        #expect(await counter.count == 0)
    }

    @Test("首次创建多层缓存目录后，新实例仍能离线读取")
    func createsMissingDirectoryAndPersists() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("artwork-new-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        // 不提前创建目录，也不依赖 URL 是否带有目录末尾的斜线。
        let dir = root.appendingPathComponent("Tsumigeya/Artwork")
        let first = ArtworkImageCache(directory: dir) { url in .init(statusCode: 200, finalURL: url, data: self.png) }
        #expect(try await first.imageData(for: address) == png)
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(files.count == 1)
        let second = ArtworkImageCache(directory: dir) { _ in
            Issue.record("首次缓存应已落盘")
            throw URLError(.notConnectedToInternet)
        }
        #expect(try await second.imageData(for: address) == png)
    }

    @Test("并发读取同一图片只发一个请求，一个等待者取消不影响其他等待者")
    func coalescesConcurrentRequests() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let counter = ArtworkFetchCounter()
        // 闸门代替固定 sleep：下载必须真的停在里面，两个调用者都进了 inFlight 才放行。
        let gate = ArtworkFetchGate()
        let cache = ArtworkImageCache(directory: dir) { url in
            await counter.increment()
            await gate.arriveAndWait()
            return .init(statusCode: 200, finalURL: url, data: self.png)
        }
        let first = Task { try await cache.imageData(for: address) }
        let second = Task { try await cache.imageData(for: address) }
        // 等到下载确实开始，再等到合并真的发生（同一 key 只剩一次下载），最后才谈取消。
        await gate.waitUntilStarted(count: 1)
        #expect(await cache.inFlightCount == 1)
        // 「搭上车」是必然事件（两个 Task 都已创建），这里等的是活性而不是时间窗口；
        // 但它必须被确认：否则第二个调用者可能等下载结束后才命中缓存，计数同样是 1，
        // 测试就会在「根本没合并」的情况下变绿。
        try await waitUntil("第二个调用者搭上同一次下载") {
            await cache.joinedCount(for: self.address) >= 2
        }
        first.cancel()
        await gate.release()
        #expect(try await second.value == png)
        _ = try await first.value
        #expect(await counter.count == 1)
        #expect(await cache.inFlightCount == 0)
    }

    @Test("损坏缓存重新下载；失败请求可以重试，失败刷新不覆盖已有有效缓存")
    func corruptionAndRetry() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let initial = ArtworkImageCache(directory: dir) { url in .init(statusCode: 200, finalURL: url, data: self.png) }
        _ = try await initial.imageData(for: address)
        let file = try #require(FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first)
        try Data("broken".utf8).write(to: file)
        let counter = ArtworkFetchCounter()
        let cache = ArtworkImageCache(directory: dir) { url in
            let attempt = await counter.increment()
            if attempt == 1 || attempt == 3 { throw URLError(.notConnectedToInternet) }
            return .init(statusCode: 200, finalURL: url, data: self.png)
        }
        do { _ = try await cache.imageData(for: address); Issue.record("首个请求应失败") } catch { }
        #expect(try await cache.imageData(for: address) == png)
        do { _ = try await cache.imageData(for: address, refreshing: true); Issue.record("刷新应失败") } catch { }
        #expect(try Data(contentsOf: file) == png)
        #expect(try await cache.imageData(for: address) == png)
        #expect(await counter.count == 3)
    }

    @Test("只接受 DLsite HTTPS 图片地址，重定向也必须留在白名单")
    func validatesAddressesAndRedirects() {
        #expect(ArtworkImageCache.normalizedURL("//img.dlsite.jp/cover.jpg")?.scheme == "https")
        #expect(ArtworkImageCache.normalizedURL("https://example.com/cover.jpg") == nil)
        #expect(ArtworkImageCache.normalizedURL("https://img.dlsite.jp.evil.example/cover.jpg") == nil)
        #expect(ArtworkImageCache.normalizedURL("https://user@img.dlsite.jp/cover.jpg") == nil)
        #expect(ArtworkImageCache.allowsRedirect(to: URL(string: "https://img.dlsite.jp/next.jpg")!))
        #expect(!ArtworkImageCache.allowsRedirect(to: URL(string: "http://img.dlsite.jp/next.jpg")!))
        #expect(!ArtworkImageCache.allowsRedirect(to: URL(string: "https://example.com/next.jpg")!))
    }

    @Test("拒绝错误状态、非法图片、超过长度上限及跨域重定向")
    func rejectsInvalidResponses() async throws {
        let cases: [(Int, URL, Data, Int64)] = [
            (404, address, png, Int64(png.count)),
            (200, address, Data("not image".utf8), 9),
            (200, address, png, 100_000),
            (200, URL(string: "https://example.com/evil.jpg")!, png, Int64(png.count)),
        ]
        for (status, finalURL, data, length) in cases {
            let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
            let cache = ArtworkImageCache(directory: dir, maxBytes: 4096) { _ in
                .init(statusCode: status, finalURL: finalURL, data: data, expectedContentLength: length)
            }
            do {
                _ = try await cache.imageData(for: address)
                Issue.record("无效响应不应被缓存")
            } catch { }
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
        }
    }

    @Test("磁盘缓存符号链接不会读取外部文件或覆盖其内容")
    func refusesSymlinkCacheEntry() async throws {
        let dir = try directory(); defer { try? FileManager.default.removeItem(at: dir) }
        let external = FileManager.default.temporaryDirectory.appendingPathComponent("outside-image-" + UUID().uuidString)
        let outsideData = Data("外部文件不得读取".utf8)
        try outsideData.write(to: external)
        defer { try? FileManager.default.removeItem(at: external) }
        let key = SHA256.hash(data: Data(address.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        let cacheFile = dir.appendingPathComponent(key).appendingPathExtension("image")
        try FileManager.default.createSymbolicLink(at: cacheFile, withDestinationURL: external)
        let counter = ArtworkFetchCounter()
        let cache = ArtworkImageCache(directory: dir) { url in
            await counter.increment()
            return .init(statusCode: 200, finalURL: url, data: self.png)
        }
        #expect(try await cache.imageData(for: address) == png)
        #expect(await counter.count == 1)
        #expect(try Data(contentsOf: external) == outsideData)
    }

    @Test("缓存目录不可写时返回有效图片并保留进程内副本")
    func diskFailureFallsBackToMemory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("artwork-cache-file-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("not a directory".utf8).write(to: root)
        let counter = ArtworkFetchCounter()
        let cache = ArtworkImageCache(directory: root) { url in
            await counter.increment()
            return .init(statusCode: 200, finalURL: url, data: self.png)
        }
        #expect(try await cache.imageData(for: address) == png)
        #expect(try await cache.imageData(for: address) == png)
        #expect(await counter.count == 1)
    }
}
