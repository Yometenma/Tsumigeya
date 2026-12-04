import AppKit
import CryptoKit
import Foundation
import ImageIO
import OSLog
import SwiftUI
import TsumigeyaCore

/// 图片是可重建缓存，与游戏资料分开保存；列表、Hero 和预览共用同一个请求。
actor ArtworkImageCache {
    struct FetchResponse: Sendable {
        let statusCode: Int
        let finalURL: URL
        let data: Data
        let expectedContentLength: Int64
        init(statusCode: Int, finalURL: URL, data: Data, expectedContentLength: Int64? = nil) {
            self.statusCode = statusCode
            self.finalURL = finalURL
            self.data = data
            self.expectedContentLength = expectedContentLength ?? Int64(data.count)
        }
    }
    typealias Fetcher = @Sendable (URL) async throws -> FetchResponse

    static let shared = ArtworkImageCache()
    static let external = ArtworkImageCache(allowsExternal: true, fetcher: fetchExternal)
    private let allowsExternal: Bool
    static let defaultMaxBytes = 32 * 1024 * 1024
    private static let logger = Logger(subsystem: "Tsumigeya", category: "图片缓存")

    private let directory: URL
    private let fetcher: Fetcher
    private let maxBytes: Int
    /// 原始字节与解码结果都放进有界 LRU，淘汰只由条数／代价上限触发。
    ///
    /// 不再用 `NSCache`：它在系统内存压力下会静默丢条目，「刚解码完就该还在」这类判据会偶发变红，
    /// 键表也会因此留下去不掉的幽灵键（`removeObject` 对已淘汰的键是空操作）。
    private var memory = BoundedStore<String, Data>(countLimit: 160, costLimit: 192 * 1024 * 1024)
    private var decoded = BoundedStore<DecodedKey, CGImage>(countLimit: 160, costLimit: 96 * 1024 * 1024)
    private var inFlight: [String: InFlight] = [:]

    /// 解码缓存的键：地址 + 目标像素尺寸。
    ///
    /// 刷新时按 `address` 扫一遍就能只淘汰这个地址的各尺寸版本，不需要额外维护反向索引。
    private struct DecodedKey: Hashable {
        let address: String
        let size: Int
    }

    /// 一次在途下载。`joined` 是搭上这趟车的调用者数，
    /// 用来确认并发合并真的发生（只靠「请求次数 == 1」区分不了「合并了」与「第二个来得太晚，命中了缓存」）。
    private struct InFlight {
        let id: UUID
        let task: Task<Data, Error>
        var joined: Int
    }

    init(directory: URL? = nil, allowsExternal: Bool = false, maxBytes: Int = ArtworkImageCache.defaultMaxBytes,
         fetcher: @escaping Fetcher = ArtworkImageCache.fetchRemote) {
        let requested = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Tsumigeya/Artwork", isDirectory: true)
        self.allowsExternal = allowsExternal
        self.directory = URL(fileURLWithPath: requested.standardizedFileURL.path, isDirectory: true)
        self.fetcher = fetcher
        self.maxBytes = max(1, maxBytes)
    }

    nonisolated static func normalizedURL(_ address: String?) -> URL? {
        guard let normalized = DLsiteParser.normalizeCoverUrl(address), let url = URL(string: normalized),
              url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return nil }
        return url
    }

    nonisolated static func allowsRedirect(to url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && normalizedURL(url.absoluteString) != nil
    }

    func imageData(for source: URL, refreshing: Bool = false) async throws -> Data {
        guard let url = allowsExternal ? MetadataNetwork.publicURL(source.absoluteString) : Self.normalizedURL(source.absoluteString) else { throw URLError(.unsupportedURL) }
        let key = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        if !refreshing, let cached = memory[key] { return cached }
        let file = directory.appendingPathComponent(key).appendingPathExtension("image")
        if !refreshing, isSafeCacheFile(file),
           let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
           values.isRegularFile == true, values.isSymbolicLink != true,
           let size = values.fileSize, size <= maxBytes,
           let data = try? Data(contentsOf: file), Self.isValidImage(data, maxBytes: maxBytes) {
            memory.set(data, for: key, cost: data.count)
            return data
        }

        let request: InFlight
        if var existing = inFlight[key] {
            existing.joined += 1
            inFlight[key] = existing
            request = existing
        } else {
            let fetcher = self.fetcher
            let limit = maxBytes
            let external = allowsExternal
            request = InFlight(id: UUID(), task: Task.detached(priority: .utility) {
                let response = try await fetcher(url)
                guard response.statusCode == 200,
                      response.expectedContentLength <= Int64(limit),
                      (external ? MetadataNetwork.publicURL(response.finalURL.absoluteString) != nil : Self.allowsRedirect(to: response.finalURL)) else { throw URLError(.badServerResponse) }
                guard Self.isValidImage(response.data, maxBytes: limit) else {
                    throw URLError(.cannotDecodeContentData)
                }
                return response.data
            }, joined: 1)
            inFlight[key] = request
        }

        do {
            let data = try await request.task.value
            if inFlight[key]?.id == request.id {
                inFlight.removeValue(forKey: key)
                if isSafeCacheFile(file) {
                    do {
                        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                        guard isSafeCacheFile(file) else { throw CocoaError(.fileWriteNoPermission) }
                        try data.write(to: file, options: .atomic)
                    } catch {
                        Self.logger.warning("图片本地缓存写入失败。")
                    }
                }
                memory.set(data, for: key, cost: data.count)
            }
            return data
        } catch {
            if inFlight[key]?.id == request.id { inFlight.removeValue(forKey: key) }
            throw error
        }
    }

    /// 本地自选封面直接在后台下采样解码，不经网络白名单。
    nonisolated static func decodeLocalFile(_ url: URL, maxPixelSize: Int) async throws -> CGImage {
        let size = max(1, min(maxPixelSize, 4096))
        return try await Task.detached(priority: .utility) {
            let data = try Data(contentsOf: url)
            guard isValidImage(data, maxBytes: LocalCoverStore.maxBytes),
                  let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: size
                  ] as CFDictionary) else {
                throw URLError(.cannotDecodeContentData)
            }
            return image
        }.value
    }

    /// actor 内按用途下采样并立即解码，避免 SwiftUI 在主线程绘制原尺寸压缩图片。
    func image(for source: URL, maxPixelSize: Int, refreshing: Bool = false) async throws -> CGImage {
        guard let url = allowsExternal ? MetadataNetwork.publicURL(source.absoluteString) : Self.normalizedURL(source.absoluteString) else {
            throw URLError(.unsupportedURL)
        }
        let size = max(1, min(maxPixelSize, 4096))
        let key = DecodedKey(address: url.absoluteString, size: size)
        if !refreshing, let cached = decoded[key] { return cached }
        let data = try await imageData(for: url, refreshing: refreshing)
        // 等待同一下载期间其他调用可能已完成解码；刷新只淘汰这个地址自己的各尺寸版本，
        // 其他游戏的解码结果保留（整表清空会让列表里所有封面重新解码一遍）。
        if refreshing { decoded.removeAll { $0.address == key.address } }
        else if let cached = decoded[key] { return cached }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: size
              ] as CFDictionary) else { throw URLError(.cannotDecodeContentData) }
        decoded.set(image, for: key, cost: image.bytesPerRow * image.height)
        return image
    }

    /// 当前进行中的下载数。并发合并的判据（测试要确认两个调用者只占一个进行中条目）。
    var inFlightCount: Int { inFlight.count }

    /// 某个地址对应的在途下载搭上了几个调用者；没有在途下载时为 0。
    func joinedCount(for url: URL) -> Int {
        guard let normalized = Self.normalizedURL(url.absoluteString) else { return 0 }
        let key = SHA256.hash(data: Data(normalized.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return inFlight[key]?.joined ?? 0
    }

    /// 某个地址在解码缓存里还留着几个尺寸版本。
    func decodedKeyCount(for url: URL) -> Int {
        guard let normalized = Self.normalizedURL(url.absoluteString) else { return 0 }
        return decoded.count { $0.address == normalized.absoluteString }
    }

    private func isSafeCacheFile(_ file: URL) -> Bool {
        guard file.deletingLastPathComponent().standardizedFileURL.path == directory.path,
              directory.resolvingSymlinksInPath().standardizedFileURL.path == directory.path else { return false }
        guard let values = try? file.resourceValues(forKeys: [.isSymbolicLinkKey]) else {
            return !FileManager.default.fileExists(atPath: file.path)
        }
        return values.isSymbolicLink != true
    }

    nonisolated static func isValidImage(_ data: Data, maxBytes: Int = defaultMaxBytes) -> Bool {
        guard !data.isEmpty, data.count <= maxBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 20_000, height <= 20_000,
              width * height <= 40_000_000 else { return false }
        return true
    }

    nonisolated static func fetchExternal(_ url: URL) async throws -> FetchResponse {
        try await MetadataNetwork.checkPublicHost(url)
        let (data, response) = try await MetadataNetwork.request(URLRequest(url: url, timeoutInterval: 30), maxBytes: defaultMaxBytes)
        // 图片不跟随重定向，避免第三方来源借图片请求访问其他地址。
        return FetchResponse(statusCode: response.statusCode, finalURL: url, data: data)
    }

    /// 复用的下载会话。`URLSession` 只有活着才能复用 TLS / HTTP/2 连接：
    /// 每个请求新建会话再 `invalidateAndCancel()`，每次都要重新握手（实测 0.74s → 0.13s）。
    /// 会话级 `ArtworkRedirectGuard` 保证重定向白名单在共享后依然生效。
    nonisolated static let remoteSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 120
        // 图片是不可变内容，磁盘缓存另有实现；HTTP 缓冲只会白占内存。
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration, delegate: redirectGuard, delegateQueue: nil)
    }()

    /// 会话与守卫必须是同一条命：守卫若被换掉，会话上的重定向白名单就失效了。
    fileprivate static let redirectGuard = ArtworkRedirectGuard()

    nonisolated static func fetchRemote(_ url: URL) async throws -> FetchResponse {
        try await fetchRemote(url, using: remoteSession)
    }

    /// 实际发请求的那一层。会话由调用方给定，测试才能确认「请求走的就是那个共享会话」。
    nonisolated static func fetchRemote(_ url: URL, using session: URLSession) async throws -> FetchResponse {
        let (bytes, response) = try await session.bytes(from: url)
        guard let response = response as? HTTPURLResponse, let finalURL = response.url else {
            throw URLError(.badServerResponse)
        }
        let expected = response.expectedContentLength
        guard expected < 0 || expected <= Int64(defaultMaxBytes) else { throw URLError(.dataLengthExceedsMaximum) }
        let data = try await Self.accumulate(bytes, expectedLength: expected, limit: defaultMaxBytes)
        return FetchResponse(statusCode: response.statusCode, finalURL: finalURL, data: data,
                             expectedContentLength: expected)
    }

    /// 把字节流按定长缓冲收成 `Data`。
    ///
    /// 逐字节 `data.append` 每条都要过一遍 `Data` 的边界与写时复制检查，4MB 实测 0.095s 对 0.016s；
    /// 先攒进 `[UInt8]` 再一次并入是同一份数据、同一处上限校验。
    /// 上限在每收下一个块时判，超限立刻停，不等到全部读完。
    nonisolated static func accumulate<Bytes: AsyncSequence>(
        _ bytes: Bytes, expectedLength: Int64, limit: Int, chunkSize: Int = 64 * 1024
    ) async throws -> Data where Bytes.Element == UInt8 {
        try await accumulateWithStats(bytes, expectedLength: expectedLength, limit: limit, chunkSize: chunkSize).data
    }

    /// 同 `accumulate`，另外回报向 `Data` 写入了几次。
    ///
    /// 这个数字就是「有没有逐字节拷贝」的判据：按块并入时它等于块数，退化成逐字节时等于字节数。
    /// 性能本身没法在单测里稳定断言，能稳定断言的是这个结构量。
    nonisolated static func accumulateWithStats<Bytes: AsyncSequence>(
        _ bytes: Bytes, expectedLength: Int64, limit: Int, chunkSize: Int = 64 * 1024
    ) async throws -> (data: Data, writes: Int) where Bytes.Element == UInt8 {
        let capacity = max(1, chunkSize)
        var buffer = [UInt8]()
        buffer.reserveCapacity(capacity)
        var data = Data()
        var writes = 0
        if expectedLength > 0, expectedLength <= Int64(limit) { data.reserveCapacity(Int(expectedLength)) }
        for try await byte in bytes {
            buffer.append(byte)
            guard buffer.count == capacity else { continue }
            guard data.count + buffer.count <= limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(contentsOf: buffer)
            writes += 1
            buffer.removeAll(keepingCapacity: true)
        }
        guard data.count + buffer.count <= limit else { throw URLError(.dataLengthExceedsMaximum) }
        data.append(contentsOf: buffer)
        writes += 1
        return (data, writes)
    }
}

/// 按条数与代价双上限淘汰的插入序缓存（最旧的先走）。
///
/// 只替代 `NSCache` 的存储职责：`NSCache` 会在内存压力下静默丢条目，于是「刚写进去就该还在」的判据
/// 会偶发变红。淘汰只由上限触发，访问不改变顺序（不做 LRU 提权）。
private struct BoundedStore<Key: Hashable, Value> {
    private var storage: [Key: Value] = [:]
    private var order: [Key] = []
    private var costs: [Key: Int] = [:]
    private var totalCost = 0
    private let countLimit: Int
    private let costLimit: Int

    init(countLimit: Int, costLimit: Int) {
        self.countLimit = max(1, countLimit)
        self.costLimit = max(1, costLimit)
    }

    subscript(key: Key) -> Value? {
        get { storage[key] }
        set {
            if let newValue { set(newValue, for: key, cost: 0) } else { remove(key) }
        }
    }

    /// 写入并记账；`cost` 只影响代价上限，不影响正确性。
    mutating func set(_ value: Value, for key: Key, cost: Int) {
        if costs[key] != nil {
            // 同名复写不改变顺序，只更新代价。
            storage[key] = value
            totalCost += cost - (costs[key] ?? 0)
            costs[key] = cost
        } else {
            storage[key] = value
            costs[key] = cost
            totalCost += cost
            order.append(key)
        }
        evictIfNeeded()
    }

    /// 删掉所有满足条件的键。返回实际删除的数量。
    @discardableResult
    mutating func removeAll(where predicate: (Key) -> Bool) -> Int {
        let doomed = order.filter(predicate)
        for key in doomed { remove(key) }
        return doomed.count
    }

    /// 满足条件的键有多少个。
    func count(where predicate: (Key) -> Bool) -> Int {
        order.reduce(0) { $0 + (predicate($1) ? 1 : 0) }
    }

    private mutating func remove(_ key: Key) {
        guard storage.removeValue(forKey: key) != nil else { return }
        totalCost -= costs.removeValue(forKey: key) ?? 0
        if let index = order.firstIndex(of: key) { order.remove(at: index) }
    }

    private mutating func evictIfNeeded() {
        while !order.isEmpty, order.count > countLimit || (totalCost > costLimit && order.count > 1) {
            remove(order[0])
        }
    }
}

private final class ArtworkRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(request.url.map(ArtworkImageCache.allowsRedirect) == true ? request : nil)
    }
}

struct CachedRemoteImage: View {
    let url: URL
    var contentMode: ContentMode = .fit
    var external = false
    var retryLabel = L("重试图片")
    var maxPixelSize = 2048
    @State private var image: CGImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: contentMode)
                    .accessibilityLabel(L("作品图片已加载"))
            } else if failed {
                Button {
                    failed = false
                    attempt += 1
                } label: {
                    Label(retryLabel, systemImage: "arrow.clockwise").font(.caption)
                }.buttonStyle(.plain)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: "\(url.absoluteString)#\(external)#\(maxPixelSize)#\(attempt)") {
            image = nil
            failed = false
            do {
                let decoded: CGImage
                if url.isFileURL {
                    decoded = try await ArtworkImageCache.decodeLocalFile(url, maxPixelSize: maxPixelSize)
                } else {
                    let cache = external ? ArtworkImageCache.external : ArtworkImageCache.shared
                    decoded = try await cache.image(for: url, maxPixelSize: maxPixelSize, refreshing: attempt > 0)
                }
                guard !Task.isCancelled else { return }
                image = decoded
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
        }
    }
}
