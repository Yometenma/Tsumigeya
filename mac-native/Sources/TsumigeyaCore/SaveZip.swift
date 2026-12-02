// zip 的读写（存档包的载体）。
//
// 用系统 `ditto`：`-c -k --sequesterRsrc --keepParent` 打包，`-x -k` 解包。不自己实现
// zip 也不引第三方依赖 —— 自己写中央目录、deflate、CRC32 出错时表现为「包打不开」，
// 会被误判成存档损坏。
//
// `ditto` 默认把扩展属性（xattr）也打进去，用 `--norsrc --noextattr` 关掉，否则包里
// 会多出 `._*` 元数据文件。它是 macOS 专有的，本模块也只跑 macOS。
//
// 不用 `/usr/bin/zip`：它处理中文文件名依赖 locale，`LANG=C` 时按 CP437 写入，解出来
// 是乱码；`ditto` 不做编码转换，原样存 UTF-8。
import Foundation

public enum SaveZip {

    /// 打一个 zip。
    ///
    /// - Parameters:
    ///   - sourceDir: 要打包的目录
    ///   - destination: 输出的 .zip 路径
    ///
    /// - Returns: 成功返回 nil；失败返回错误说明
    ///
    /// 用 `ditto` 而不是 `zip`：后者处理中文文件名依赖 locale。
    public static func create(
        sourceDir: String, destination: String,
        fileManager: FileManager = .default
    ) -> String? {
        guard fileManager.fileExists(atPath: sourceDir) else {
            return String(format: L10n.string("源目录不存在：%@"), "\(sourceDir)")
        }
        // 目标目录必须存在（ditto 不会帮我们建）
        let destDir = (destination as NSString).deletingLastPathComponent
        if !fileManager.fileExists(atPath: destDir) {
            do {
                try fileManager.createDirectory(
                    atPath: destDir, withIntermediateDirectories: true)
            } catch {
                return String(format: L10n.string("建目标目录失败：%@"), "\(error.localizedDescription)")
            }
        }
        // 已存在就删掉（否则 ditto 会追加/报错）
        if fileManager.fileExists(atPath: destination) {
            try? fileManager.removeItem(atPath: destination)
        }

        let result = run("/usr/bin/ditto", [
            "-c",              // create archive
            "-k",              // 用 zip 格式
            "--sequesterRsrc", // 把资源分叉放到 __MACOSX/ 而不是弄坏文件
            "--norsrc",        // 不打扩展属性（存档不需要 mac 元数据垃圾）
            "--noextattr",     // 同上
            sourceDir, destination,
        ])
        if let error = result.stderr, !error.isEmpty {
            return String(format: L10n.string("ditto 打包失败：%@"), "\(error.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return result.exitCode == 0 ? nil : String(format: L10n.string("ditto 返回 %@"), "\(result.exitCode)")
    }

    /// 解一个 zip 到目标目录。
    ///
    /// - Returns: 成功返回 nil；失败返回错误说明
    ///
    /// 目标目录不存在时会被创建；已存在的内容不删 —— 旧文件备份由调用方
    /// （`SaveArchiveIO.import`）负责。
    public static func extract(
        archive: String, to destination: String,
        fileManager: FileManager = .default
    ) -> String? {
        guard fileManager.fileExists(atPath: archive) else {
            return String(format: L10n.string("存档包不存在：%@"), "\(archive)")
        }
        if !fileManager.fileExists(atPath: destination) {
            do {
                try fileManager.createDirectory(
                    atPath: destination, withIntermediateDirectories: true)
            } catch {
                return String(format: L10n.string("建目标目录失败：%@"), "\(error.localizedDescription)")
            }
        }

        let result = run("/usr/bin/ditto", [
            "-x", "-k",
            "--noextattr",   // 不解出扩展属性
            "--noqtn",       // 不解出 quarantine（存档不是下载的软件）
            archive, destination,
        ])
        if let error = result.stderr, !error.isEmpty {
            return String(format: L10n.string("ditto 解包失败：%@"), "\(error.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return result.exitCode == 0 ? nil : String(format: L10n.string("ditto 返回 %@"), "\(result.exitCode)")
    }

    // MARK: - 执行

    /// 跑一个子进程并收集 stdout/stderr。
    struct RunResult {
        let exitCode: Int32
        let stdout: String?
        let stderr: String?
    }

    static func run(_ executable: String, _ arguments: [String]) -> RunResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        // 必须读 pipe，否则子进程写满缓冲区后会阻塞（经典死锁）
        process.standardOutput = outPipe
        process.standardError = errPipe
        // 显式设置 locale：SSH/launchctl 起的进程 LANG 常为空，ditto 与底层工具
        // 可能按 C locale 处理文件名。
        var env = ProcessInfo.processInfo.environment
        env["LANG"] = "en_US.UTF-8"
        env["LC_ALL"] = "en_US.UTF-8"
        env["LC_CTYPE"] = "en_US.UTF-8"
        process.environment = env

        do {
            try process.run()
        } catch {
            return RunResult(
                exitCode: -1, stdout: nil,
                stderr: String(format: L10n.string("启动 %@ 失败：%@"), "\(executable)", "\(error.localizedDescription)"))
        }
        process.waitUntilExit()

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        return RunResult(
            exitCode: process.terminationStatus,
            stdout: String(data: outData, encoding: .utf8),
            stderr: String(data: errData, encoding: .utf8))
    }
}
