// 解压层：系统 bsdtar 的安全解压。
// 必须先 `tar -tf` 列出全部条目并逐条校验，全部过关才建目标目录再 `tar -xf`。bsdtar 自己也会拦路径穿越，
// 但那是已经开始写包内其它文件之后才拦；本层的语义是动一个字节之前就整包拒掉。
// `LANG` / `LC_ALL` / `LC_CTYPE` 三个变量一律强制 UTF-8，不看外部值：无 LANG 时 bsdtar 把非 ASCII 名输出成
// 八进制转义，「拒绝反斜杠」的安全判据会把含中文名的包整包拒掉。latin1 兜底解码只为让判据仍能跑。
import Foundation

// MARK: - 错误类型

/// 解压层的失败原因。三者必须分开，糊成一句「解压失败」用户查不出是哪一环：`unsafeArchive` 包本身
/// 恶意或损坏、`archiveNotFound` 我们找错文件、`extractFailed` tar 自己报错（原话给用户看）。
public enum ExtractError: Error, LocalizedError, Sendable, Equatable {

    /// 归档里某条路径不安全。`entry` 是触发拒绝的原始条目（排障用）。
    case unsafeArchive(entry: String)
    /// 压缩包文件不存在。
    case archiveNotFound(archive: String)
    /// tar 执行失败。`message` 里带 tar 自己的 stderr 尾巴。
    case extractFailed(message: String)

    /// 给人看的中文说明（UI 直接显示）。
    public var message: String {
        switch self {
        case .unsafeArchive(let entry):
            return String(format: L10n.string("压缩包里的路径不安全：%@"), "\(entry)")
        case .archiveNotFound(let archive):
            return String(format: L10n.string("找不到压缩包：%@"), "\(archive)")
        case .extractFailed(let message):
            return String(format: L10n.string("解压失败：%@"), "\(message)")
        }
    }

    /// `LocalizedError`：让 `error.localizedDescription` 与 UI 拿到同一句中文。
    public var errorDescription: String? { message }
}

// MARK: - 解压

public enum Extract {

    /// 系统 bsdtar 的绝对路径。macOS 的 `/usr/bin/tar` 就是 bsdtar（不是 GNU tar），不查 PATH—— PATH 上可能有 brew 装的 GNU tar，行为不一样。
    public static let tarPath = "/usr/bin/tar"

    /// 强制给 tar 用的 UTF-8 locale（见文件头「locale 必须无条件强制」）。
    public static let utf8Locale = "en_US.UTF-8"

    /// 本机有没有可用的 tar（测试里决定 skip / 做守卫）。
    public static func hasSystemTar() -> Bool {
        FileManager.default.isExecutableFile(atPath: tarPath)
    }

    // MARK: 路径安全校验（纯函数）

    /// 单条归档路径的安全校验（纯函数，不碰磁盘，可对几千条无成本调用）。
    /// 6 条判据：空 / 控制字符 / 反斜杠 / 绝对路径 / 盘符路径 / `..` 段。
    /// 必须按 `entry.utf8` 字节判，不用 `hasPrefix` / `split`：Swift 的 String 按字素簇比较，`/` 或 `\` 后跟一个
    /// 组合标记就合成一个 Character，`contains` / `split` 会静默失效。ASCII 区间 latin1 与 UTF-8 字节一致，
    /// 所以兜底解码不影响结论。
    public static func assertSafeEntry(_ entry: String) throws {
        let bytes = Array(entry.utf8)

        // 1. 空
        guard !bytes.isEmpty else {
            throw ExtractError.unsafeArchive(entry: entry)
        }

        // 控制字符（U+0000-U+001F 与 U+007F）。不用 `CharacterSet.controlCharacters`：那个集合更宽，
        // 会拒掉合法路径，判据就不一致了。
        for byte in bytes where byte < 0x20 || byte == 0x7F {
            throw ExtractError.unsafeArchive(entry: entry)
        }

        // 3. 反斜杠（既是 Windows 路径穿越，也是 tar 八进制转义那种输出）
        for byte in bytes where byte == 0x5C {
            throw ExtractError.unsafeArchive(entry: entry)
        }

        // 4. 绝对路径（以 `/` 开头）
        if bytes[0] == 0x2F {
            throw ExtractError.unsafeArchive(entry: entry)
        }

        // 5. 盘符绝对路径（`^[A-Za-z]:`）
        if bytes.count >= 2,
           isASCIIAlpha(bytes[0]),
           bytes[1] == 0x3A {          // ':'
            throw ExtractError.unsafeArchive(entry: entry)
        }

        // `..` 段只看非空段；`file..name.txt` / `a..b` 是合法文件名，不能误伤。
        for segment in bytes.split(separator: 0x2F, omittingEmptySubsequences: true) {
            if segment.count == 2, segment[segment.startIndex] == 0x2E,
               segment[segment.startIndex + 1] == 0x2E {
                throw ExtractError.unsafeArchive(entry: entry)
            }
        }
    }

    // MARK: 环境变量

    /// 给 tar 子进程的环境变量。`Process.environment` 是整体替换，所以先拷父环境再覆盖三个 locale 键，
    /// 否则 PATH 会一起丢。`LC_CTYPE` 单独也能决定 bsdtar 是否转义，而 `LC_ALL` 又会盖掉它，三个都设。
    public static func tarEnv(base: [String: String] = ProcessInfo.processInfo.environment)
        -> [String: String] {
        var env = base
        env["LANG"] = utf8Locale
        env["LC_ALL"] = utf8Locale
        env["LC_CTYPE"] = utf8Locale
        return env
    }

    // MARK: 解压

    /// 把 `archive` 解压到 `destination`。顺序：包存在 → `tar -tf` 全量校验 → 才建目标目录 → `tar -xf`。
    /// `--no-same-owner` 放在 `-xf` 之后、`-C` 之前，避免把归档里的 uid/gid 落盘，也让退出码可靠。
    public static func extractArchive(archive: String, to destination: String) throws {
        guard FileManager.default.fileExists(atPath: archive) else {
            throw ExtractError.archiveNotFound(archive: archive)
        }

        let env = tarEnv()

        // 一次拿完整清单再校验。边列边解时，校验到第 N 条，前面几条已经落地了。
        let listing = runTar(["-tf", archive], env: env)
        guard listing.status == 0 else {
            throw ExtractError.extractFailed(
                message: String(format: L10n.string("列出条目失败（tar 退出码 %@）："), "\(listing.status)")
                    + summarize(listing.stderr))
        }

        for entry in listingEntries(from: listing.stdout) {
            try assertSafeEntry(entry)
        }

        do {
            try FileManager.default.createDirectory(
                atPath: destination, withIntermediateDirectories: true)
        } catch {
            throw ExtractError.extractFailed(
                message: String(format: L10n.string("创建目标目录失败：%@"), "\(error.localizedDescription)"))
        }

        var args = ["-xf", archive]
        args.append("--no-same-owner")
        args += ["-C", destination]

        let result = runTar(args, env: env)
        guard result.status == 0 else {
            throw ExtractError.extractFailed(
                message: String(format: L10n.string("tar 退出码 %@：%@"), "\(result.status)", "\(summarize(result.stderr))"))
        }
    }

    // MARK: - 内部：跑 tar

    /// 跑一次 tar。必须先 `readDataToEndOfFile()` 读完 stdout 再 `waitUntilExit()`：反过来在输出超过管道缓冲
    /// （约 64KB）时死锁，`tar -tf` 对大包很容易超。stderr 用 Pipe 而不是空设备：失败时 tar 的原话是唯一线索。
    private static func runTar(_ args: [String], env: [String: String])
        -> (stdout: String, stderr: String, status: Int32) {
        #if os(macOS)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tarPath)
        process.arguments = args
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
        } catch {
            // `Process.run()` 对「可执行文件不存在」是同步抛错。tar 缺失按解压失败报，不按包不安全报。
            return ("", String(format: L10n.string("无法启动 tar（%@）：%@"), "\(tarPath)", "\(error.localizedDescription)"), 127)
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()

        return (decode(outData), decode(errData), process.terminationStatus)
        #else
        return ("", L10n.string("当前平台不支持调用系统 tar"), 127)
        #endif
    }

    /// 先试 UTF-8，失败回落 latin1。回落不是为了凑合能读，是为了不因为解码失败就放行：
    /// UTF-8 解码失败时返回空串，等于一条条目都没校验过。
    private static func decode(_ data: Data) -> String {
        String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
    }

    /// 按字节（0x0A / 0x0D）切条目。用 `split(separator: "\n")` 对 CRLF 只切出 1 行：
    /// `\r\n` 是一个 Character，匹配不到 `"\n"`。
    static func listingEntries(from text: String) -> [String] {
        var entries: [String] = []
        var current: [UInt8] = []

        func flush() {
            if !current.isEmpty {
                entries.append(String(decoding: current, as: UTF8.self))
                current.removeAll(keepingCapacity: true)
            }
        }

        for byte in text.utf8 {
            if byte == 0x0A || byte == 0x0D {   // \n / \r
                flush()
            } else {
                current.append(byte)
            }
        }
        flush()
        return entries
    }

    /// 把 tar 的 stderr 压成一行可读的尾巴（UI 显示用）。
    ///
    /// 只取最后 3 行 + 截断：tar 有时会刷几十行警告，全塞进错误气泡里会把真正的那句埋掉。
    static func summarize(_ stderr: String) -> String {
        let lines = stderr
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return L10n.string("（tar 没有输出错误信息）") }

        let tail = lines.suffix(3).joined(separator: " | ")
        return tail.count > 400 ? String(tail.prefix(400)) + "…" : tail
    }

    /// ASCII 字母（盘符判据用）。
    ///
    /// 手写而不是 `Character.isLetter`：后者对非 ASCII 字母也返回 true，
    /// 会把 `中:` 这种条目当成盘符（虽然无害，但判据要与 `[A-Za-z]` 严格一致）。
    private static func isASCIIAlpha(_ byte: UInt8) -> Bool {
        (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
    }
}
