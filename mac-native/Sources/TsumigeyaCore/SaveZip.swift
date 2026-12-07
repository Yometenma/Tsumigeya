// 通过 macOS ditto 读写存档 zip（--norsrc --noextattr 避免写入 ._* 扩展属性文件）。
import Foundation

public enum SaveZip {

    /// 解一个 zip 到目标目录（成功返回 nil）。
    ///
    /// 目标目录不存在时会被创建；已存在的内容不删，旧文件备份由 `SaveArchiveIO.import` 负责。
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
                return String(format: L10n.string("创建目标目录失败：%@"), "\(error.localizedDescription)")
            }
        }

        #if os(macOS)
        let result = run("/usr/bin/ditto", [
            "-x", "-k",
            "--noextattr",
            "--noqtn",
            archive, destination,
        ])
        if let error = result.stderr, !error.isEmpty {
            return String(format: L10n.string("ditto 解包失败：%@"), "\(error.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return result.exitCode == 0 ? nil : String(format: L10n.string("ditto 返回 %@"), "\(result.exitCode)")
        #else
        return ZipReader.extract(archive: archive, to: destination, fileManager: fileManager)
        #endif
    }

    // MARK: - 执行

    #if os(macOS)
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
        process.standardOutput = outPipe
        process.standardError = errPipe
        // SSH/launchctl 起的进程 LANG 常为空，显式设为 UTF-8 避免 ditto 按 C locale 处理文件名。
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

        // 在 waitUntilExit 之前并发排空双管道，避免输出超过缓冲区导致死锁。
        let group = DispatchGroup()
        nonisolated(unsafe) var errData = Data()
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()

        return RunResult(
            exitCode: process.terminationStatus,
            stdout: String(data: outData, encoding: .utf8),
            stderr: String(data: errData, encoding: .utf8))
    }
    #endif
}
