// 依赖下载：架构名解析 + 下载器。选构建不在本文件，见下面那条 MARK。
// `Arch` 只有一条映射：`currentArch()` 返回 `x64` / `arm64`，而 manifest 的键是 `x86_64` / `arm64`。
// 下载器分两层：`DownloadTransport` 只负责打开 HTTP 响应，状态码检查 / 写临时文件 / 进度 / 取消都在
// `Downloader`，测试用假 transport 就能覆盖真判据而不联网。
// 取消靠 `withTaskCancellationHandler` 调 `DownloadResponse.cancel()` 结束字节流：只查 `Task.isCancelled`
// 不行，`for try await` 卡在等下一条数据时根本不会执行到那行检查。
import Darwin
import Foundation
import Synchronization

// MARK: - 架构

/// 目标架构（mac 只需两种）。`rawValue` 与 `currentArch()` / `BinaryPaths` 的拼法一致，
/// manifest 用 `x86_64`，映射集中在 `manifestKey`。
public enum Arch: String, Sendable, CaseIterable {
    case arm64
    /// Intel。注意 `rawValue` 是 `x64`（不是 `x86_64`），见上面的注释。
    case x64

    /// manifest 的 `dependencies[name]` 里的架构键名。
    public var manifestKey: String {
        switch self {
        case .arm64: return "arm64"
        case .x64: return "x86_64"
        }
    }

    /// 从任意写法解析（`x64` / `x86_64` / `amd64` / `arm64` / `aarch64`）。返回 nil 表示认不出来，不猜：
    /// 猜错会装成另一个架构的二进制。
    public init?(archName: String) {
        switch archName.lowercased() {
        case "arm64", "aarch64": self = .arm64
        case "x64", "x86_64", "amd64": self = .x64
        default: return nil
        }
    }

    /// 只做一条映射，其余原样返回。manifest 是外部数据，传进 `ia32` 之类时正确行为是按名字查表、
    /// 查不到再报缺构建，而不是提前抛出「架构名不认识」，后者会让错误信息跑偏。
    public static func manifestKey(for rawArch: String) -> String {
        rawArch == "x64" ? "x86_64" : rawArch
    }

    /// 当前运行架构。必须运行时判断，不能只看 `#if arch(arm64)`：Rosetta 下那个条件仍成立，
    /// 而这时要装的是 x86_64 的依赖。判据是 `sysctl.proc_translated`。
    public static func current() -> Arch {
        var translated: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let ok = sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0)
        if ok == 0 && translated == 1 {
            return .x64
        }
        #if arch(arm64)
        return .arm64
        #else
        return .x64
        #endif
    }
}

// MARK: - 选构建（不在这里实现）
// 选构建只有一个来源：`EngineInstaller.pickBuild(spec:arch:)`，它覆盖实测的三种清单形态
// （`universal`；`arm64` + `x86_64`；键上分架构但链接相同）。再写第二份必然与它分叉。

// MARK: - 下载错误

/// 下载失败的分类。
///
/// `Equatable` 是为了测试能直接断言具体分支 —— 纯字符串比较会把
/// 「HTTP 404」和「写文件失败」误判成同一类错误（文案都是「下载失败」）。
public enum DownloadError: Error, Sendable, Equatable, LocalizedError {
    /// URL 根本拼不出来（`"not a url"`、空串）。
    case invalidURL(String)
    /// HTTP 状态码不是 2xx。必须明确报错：404 的页面体是 HTML，会被原样写进 `.zip`，解压时报「不是压缩包」，
    /// 用户看到的是解压失败，真正原因（地址失效 / 版本下架）一个字都不露。
    case httpStatus(code: Int, url: String)
    /// 任务被取消（等价于 `CancellationError`，见文件头「取消的落点」）。
    case cancelled
    /// 传输层异常（连不上、TLS 失败、连接中途断开）。
    case transport(reason: String)
    /// 写本地文件失败（磁盘满 / 只读目录）。
    case writeFailed(path: String, reason: String)

    public var errorDescription: String? { message }

    /// 给人看的中文说明。
    public var message: String {
        switch self {
        case .invalidURL(let raw):
            return String(format: L10n.string("下载地址不合法：%@"), "\(raw)")
        case .httpStatus(let code, let url):
            return String(format: L10n.string("下载失败：HTTP %@\n地址：%@"), "\(code)", "\(url)")
        case .cancelled:
            return L10n.string("下载已取消。")
        case .transport(let reason):
            return String(format: L10n.string("下载失败：%@"), "\(reason)")
        case .writeFailed(let path, let reason):
            return String(format: L10n.string("写出下载文件失败：%@\n原因：%@"), "\(path)", "\(reason)")
        }
    }
}

// MARK: - 下载进度

/// 一次进度回调的载荷。
public struct DownloadProgress: Sendable, Equatable {
    /// 已下载字节数（累计），不是这次读到的块。
    public var receivedBytes: Int64
    /// 总字节数。nil = 服务器没给 content-length（chunked / 压缩流）。UI 必须能处理 nil：
    /// 当成 0 会让进度条显示 0%，用户以为下载没动。
    public var totalBytes: Int64?

    public init(receivedBytes: Int64, totalBytes: Int64?) {
        self.receivedBytes = receivedBytes
        self.totalBytes = totalBytes
    }
}

// MARK: - 传输层抽象（可注入）

/// 一次 HTTP 响应的「头 + 字节流」。`bytes` 是块级的：逐字节 `AsyncBytes` 在 244MB 的 RTP 上
/// 每个字节一次 await，慢到不可接受。
public struct DownloadResponse: Sendable {
    /// HTTP 状态码。非 HTTP 响应（理论上不该发生）会给 `-1`。
    public let statusCode: Int
    /// `content-length`（`nil` = 未知）。
    public let totalBytes: Int64?
    /// 响应体。消费方 `break` / 任务取消时必须调 `cancel()`，否则 URLSession 会继续拉。
    public let bytes: AsyncThrowingStream<Data, any Error>
    /// 主动中止。幂等：多次调用只生效一次。
    public let cancel: @Sendable () -> Void

    public init(
        statusCode: Int, totalBytes: Int64?,
        bytes: AsyncThrowingStream<Data, any Error>,
        cancel: @escaping @Sendable () -> Void
    ) {
        self.statusCode = statusCode
        self.totalBytes = totalBytes
        self.bytes = bytes
        self.cancel = cancel
    }
}

/// 「打开一个下载」的能力（网络层的唯一边界）。生产实现是 `URLSessionTransport`，测试注入假实现、
/// 永不联网；状态码检查留在可测的那一侧。
public protocol DownloadTransport: Sendable {
    /// 打开 `url` 并返回响应。transport 不检查 2xx，那是 `Downloader` 的判据。
    func open(_ url: String) async throws -> DownloadResponse
}

// MARK: - URLSession 实现

/// `URLSession` 的下载实现。不做任何业务判断：状态码照样返回（哪怕是 404），由 `Downloader` 决定
/// 这是不是失败，这样「404 报错」测的是真判据。系统代理 `URLSession` 默认就会读，不需要显式装配。
public final class URLSessionTransport: DownloadTransport, Sendable {

    private let configuration: URLSessionConfiguration

    /// - Parameter configuration: `.ephemeral`（默认）不写磁盘缓存 ——
    ///   依赖包动辄 100MB+，缓存只会白占用户磁盘。
    public init(configuration: URLSessionConfiguration = .ephemeral) {
        self.configuration = configuration
    }

    public func open(_ url: String) async throws -> DownloadResponse {
        guard let parsed = URL(string: url), parsed.scheme != nil else {
            throw DownloadError.invalidURL(url)
        }

        let delegate = BodyStreamDelegate()
        let session = URLSession(
            configuration: configuration, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: URLRequest(url: parsed))
        delegate.attach(task: task, session: session)

        // 字节流的取消必须能回溯到 URLSession 任务，否则「取消」只是不再读，
        // 底层还在继续下载（用户会看到流量继续涨）。
        let (stream, chunks) = AsyncThrowingStream<Data, any Error>.makeStream()
        delegate.attach(chunks: chunks)
        chunks.onTermination = { @Sendable _ in
            delegate.cancel()
        }

        let head: BodyStreamDelegate.Head = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<BodyStreamDelegate.Head, any Error>) in
                delegate.attach(head: continuation)
                task.resume()
            }
        } onCancel: {
            delegate.cancel()
        }

        return DownloadResponse(
            statusCode: head.statusCode,
            totalBytes: head.totalBytes,
            bytes: stream,
            cancel: { delegate.cancel() }
        )
    }
}

/// 把 `URLSessionDataDelegate` 的回调桥成「一个头 + 一个块流」。
///
/// 全部状态在 `Mutex` 里读写：delegate 的回调来自 URLSession 的内部串行队列，
/// 而 `open()` / `cancel()` 来自调用方的并发域 —— 不同步的话，
/// 「取消」与「收到 response」会互相覆盖对方的 continuation（概率低，但一发生就是挂死）。
///
/// `NSObject` 的继承让它在 delegate 位置仍要标 `Sendable`；这里不是 `@unchecked` ——
/// 所有可变状态都进了 `Mutex`，编译器能自己确认这一点。
final class BodyStreamDelegate: NSObject, URLSessionDataDelegate, Sendable {

    /// `open()` 需要等到的响应头。
    struct Head: Sendable {
        let statusCode: Int
        let totalBytes: Int64?
    }

    /// 一把锁包住的全部可变状态。
    private struct State {
        var headContinuation: CheckedContinuation<Head, any Error>?
        var chunkContinuation: AsyncThrowingStream<Data, any Error>.Continuation?
        var task: URLSessionTask?
        var session: URLSession?
        var didFinish = false
        var isCancelled = false
    }

    private let state = Mutex(State())

    func attach(task: URLSessionTask, session: URLSession) {
        let alreadyCancelled = state.withLock { state -> Bool in
            state.task = task
            state.session = session
            return state.isCancelled
        }
        if alreadyCancelled { task.cancel() }
    }

    func attach(chunks: AsyncThrowingStream<Data, any Error>.Continuation) {
        state.withLock { $0.chunkContinuation = chunks }
    }

    func attach(head: CheckedContinuation<Head, any Error>) {
        let rejected = state.withLock { state -> Bool in
            if state.didFinish || state.isCancelled { return true }
            state.headContinuation = head
            return false
        }
        if rejected { head.resume(throwing: DownloadError.cancelled) }
    }

    /// 取消（幂等）。
    func cancel() {
        // 取出待办与「是不是第一个取消者」必须在同一次加锁里完成：分两次时中间插进来的
        // `didCompleteWithError` 可能已经取走 continuation，第二次读到 nil 会让它永不 resume。
        let pending = state.withLock { state -> (head: CheckedContinuation<Head, any Error>?, chunks: AsyncThrowingStream<Data, any Error>.Continuation?, task: URLSessionTask?, session: URLSession?)? in
            guard !state.isCancelled else { return nil }
            state.isCancelled = true
            let value = (state.headContinuation, state.chunkContinuation, state.task, state.session)
            state.headContinuation = nil
            state.chunkContinuation = nil
            return value
        }
        guard let pending else { return }

        pending.task?.cancel()
        pending.head?.resume(throwing: DownloadError.cancelled)
        pending.chunks?.finish(throwing: DownloadError.cancelled)
        pending.session?.invalidateAndCancel()
    }

    // MARK: URLSessionDataDelegate

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        let http = response as? HTTPURLResponse
        let total: Int64? = response.expectedContentLength > 0
            ? Int64(response.expectedContentLength)
            : nil

        let snapshot = state.withLock { state -> (CheckedContinuation<Head, any Error>?, Bool) in
            let pendingHead = state.headContinuation
            state.headContinuation = nil
            return (pendingHead, state.isCancelled)
        }

        // 非 2xx 也用 `.allow`：状态码由 `Downloader` 判定。改成 `.cancel` 会先把错误换成
        // `URLError.cancelled`，把 404 这个真正原因盖掉。
        snapshot.0?.resume(returning: Head(statusCode: http?.statusCode ?? -1, totalBytes: total))
        completionHandler(snapshot.1 ? .cancel : .allow)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data
    ) {
        let snapshot = state.withLock { state -> (AsyncThrowingStream<Data, any Error>.Continuation?, Bool) in
            (state.chunkContinuation, state.isCancelled)
        }
        guard !snapshot.1 else { return }
        snapshot.0?.yield(data)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?
    ) {
        let snapshot = state.withLock { state -> (CheckedContinuation<Head, any Error>?, AsyncThrowingStream<Data, any Error>.Continuation?, Bool, URLSession?) in
            state.didFinish = true
            let value = (state.headContinuation, state.chunkContinuation, state.isCancelled, state.session)
            state.headContinuation = nil
            state.chunkContinuation = nil
            return value
        }
        let (pendingHead, pendingChunks, cancelled, heldSession) = snapshot

        // 没收到 response 就结束 = 连接层失败（DNS / TLS / 超时）
        if let pendingHead {
            pendingHead.resume(throwing: cancelled
                ? DownloadError.cancelled
                : DownloadError.transport(reason: error?.localizedDescription ?? L10n.string("连接提前结束")))
        }
        if let pendingChunks {
            if cancelled {
                pendingChunks.finish(throwing: DownloadError.cancelled)
            } else if let error {
                pendingChunks.finish(throwing: DownloadError.transport(reason: error.localizedDescription))
            } else {
                pendingChunks.finish()
            }
        }
        heldSession?.finishTasksAndInvalidate()
    }
}

// MARK: - 下载器（业务判据全在这一层）

/// 顺序写文件的小句柄。字段全是 `let`，`FileHandle` 与 `String` 本身都是 Sendable，不需要 `@unchecked`。
/// 约束仍在调用方：一个下载一个 sink，只在同一个 async 调用链里顺序使用，内部不加锁。
final class FileSink: Sendable {
    private let path: String
    private let handle: FileHandle

    init(path: String) throws {
        // `self.path` 必须先赋值：Swift 要求初始化器要么全部初始化，要么 throw。
        self.path = path
        let url = URL(fileURLWithPath: path)
        let parent = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: parent, withIntermediateDirectories: true)
        } catch {
            throw DownloadError.writeFailed(path: path, reason: error.localizedDescription)
        }
        guard FileManager.default.createFile(atPath: path, contents: nil) else {
            throw DownloadError.writeFailed(path: path, reason: L10n.string("无法创建文件"))
        }
        do {
            handle = try FileHandle(forWritingTo: url)
        } catch {
            throw DownloadError.writeFailed(path: path, reason: error.localizedDescription)
        }
    }

    func append(_ data: Data) throws {
        do {
            try handle.write(contentsOf: data)
        } catch {
            throw DownloadError.writeFailed(path: path, reason: error.localizedDescription)
        }
    }

    func close() {
        try? handle.close()
    }

    /// 失败 / 取消时关掉句柄并删掉半截文件。留着半截 `xxx.zip`，下一轮命中「文件已存在就跳过」会去解压
    /// 残缺包，报的还是「解压失败」，与真正的原因（下载断了）完全对不上。
    func abort() {
        try? handle.close()
        try? FileManager.default.removeItem(atPath: path)
    }
}

/// 依赖下载器。
///
/// 用法（生产）：
/// ```swift
/// let downloader = Downloader()                     // URLSessionTransport
/// try await downloader.download(link, to: archivePath) { p in ... }
/// ```
/// 测试注入假 transport：
/// ```swift
/// let downloader = Downloader(transport: ScriptedTransport { _ in ... })
/// ```
public struct Downloader: Sendable {

    private let transport: any DownloadTransport

    public init(transport: any DownloadTransport = URLSessionTransport()) {
        self.transport = transport
    }

    /// 下载到指定路径。`destination` 已存在会被截断覆盖，父目录自动创建；`onProgress` 每收到一块回调一次
    /// （累计值），不要在回调里做重活。失败时不留下半截文件。
    public func download(
        _ urlString: String,
        to destination: String,
        onProgress: @Sendable (DownloadProgress) -> Void = { _ in }
    ) async throws {
        let response = try await transport.open(urlString)

        guard (200..<300).contains(response.statusCode) else {
            // 先中止底层传输再抛：否则 URLSession 还在拉那个 404 的 HTML 页面
            response.cancel()
            throw DownloadError.httpStatus(code: response.statusCode, url: urlString)
        }

        let sink = try FileSink(path: destination)
        var received: Int64 = 0

        do {
            try await withTaskCancellationHandler {
                for try await chunk in response.bytes {
                    // 每块检查一次取消：只靠 onCancel 里的流结束是不够的 ——
                    // 如果取消恰好发生在「块已经到、下一块还没来」之间，这行能立刻退出。
                    if Task.isCancelled { throw DownloadError.cancelled }
                    try sink.append(chunk)
                    received += Int64(chunk.count)
                    onProgress(DownloadProgress(
                        receivedBytes: received, totalBytes: response.totalBytes))
                }
            } onCancel: {
                response.cancel()
            }
            // 循环正常结束也要查一次取消：Task 取消时 `for try await` 可能只是安静结束而不抛错，
            // 于是「取消」会被当成「下载完成」。
            if Task.isCancelled { throw DownloadError.cancelled }
        } catch let error as DownloadError {
            // 取消要把半截文件删掉（见 FileSink.abort）
            sink.abort()
            throw error
        } catch is CancellationError {
            sink.abort()
            throw DownloadError.cancelled
        } catch {
            sink.abort()
            throw DownloadError.transport(reason: error.localizedDescription)
        }

        sink.close()
    }

    /// 下载到临时文件，返回 URL（调用方负责删除）。路径是 `<tmp>/tsumigeya-download-<uuid>/<原始文件名>`：
    /// 保留原名是因为上游有些包（nwjs 的 zip）靠文件名判断平台。
    public func downloadToTemporaryFile(
        _ urlString: String,
        onProgress: @Sendable (DownloadProgress) -> Void = { _ in }
    ) async throws -> URL {
        guard let parsed = URL(string: urlString), parsed.scheme != nil else {
            throw DownloadError.invalidURL(urlString)
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsumigeya-download-\(UUID().uuidString)")
        let file = directory.appendingPathComponent(Self.suggestedFileName(from: urlString))

        do {
            try await download(urlString, to: file.path, onProgress: onProgress)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        return file
    }

    /// 从下载地址推出落地文件名（去掉 query，空则 `download.bin`）。
    ///
    /// `Installer` 的 `archiveName` 也走这里 —— 两处「从 URL 取文件名」必须同源，
    /// 否则同一个包在两处会得到不同名字，缓存/断点续传之类的后续优化全会踩坑。
    public static func suggestedFileName(from link: String) -> String {
        guard let url = URL(string: link) else { return "download.bin" }
        let last = url.lastPathComponent
        return last.isEmpty ? "download.bin" : last
    }
}

// MARK: - 生产装配（这条线不通，上面所有判据都等于没写）

extension InstallEnvironment {

    /// 真实网络 + 真实 tar 的 `InstallEnvironment`（`EngineInstaller.install/update` 的生产入口）。
    /// `Downloader` 与 `Extract` 各自有测试、都全绿，但没人把两者拼成链路时，生产代码里就永远只有测试在用它们。
    /// `extract` 直接解到 `destination` 并保留单层目录，拍平与否由 `DependencySpec.keepSingleDir` 在调用方决定。
    public static func live(
        transport: any DownloadTransport = URLSessionTransport(),
        fileManager: FileManager = .default
    ) -> InstallEnvironment {
        let downloader = Downloader(transport: transport)

        return InstallEnvironment(
            download: { url, destination, onProgress in
                // 需要「字节数」返回值，而 `Downloader.download` 只回调不返回：用一个只写一次的小盒子接住最后一次累计值。
                let box = FinalBytes()
                try await downloader.download(url, to: destination) { progress in
                    box.set(progress.receivedBytes)
                    onProgress?(progress.receivedBytes, progress.totalBytes)
                }
                // 空文件（零字节）时一次回调都不会有 → 返回 0，不是 nil
                return box.value
            },
            extract: { archive, destination in
                try Extract.extractArchive(archive: archive, to: destination)
            },
            fileManager: fileManager
        )
    }
}

/// 「累计字节」的单次写入盒子（`InstallEnvironment.download` 要求返回 `Int64`）。
///
/// `Mutex` 而不是 `@unchecked Sendable`：写入发生在 `Downloader` 的顺序回调里，
/// 读取发生在它返回之后 —— 本可以断言「没有并发」，但这里加锁的代价可以忽略，
/// 换来编译器自己认的 `Sendable`，将来回调换成并发投递也不会静默写坏。
private final class FinalBytes: Sendable {
    private let stored = Mutex<Int64>(0)

    var value: Int64 { stored.withLock { $0 } }

    func set(_ bytes: Int64) { stored.withLock { $0 = bytes } }
}
