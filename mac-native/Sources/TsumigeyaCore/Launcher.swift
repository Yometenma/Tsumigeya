// 游戏进程启动：stdio 须接 FileHandle.nullDevice，避免退出启动器后游戏收到 SIGPIPE 崩溃。
import Foundation
#if canImport(AppKit)
import AppKit
#endif
import os

/// 一次 spawn 的结果。
public struct SpawnOutcome: Sendable {
    public let ok: Bool
    public let pid: Int32?
    public let failure: LaunchFailure?
    /// 给上层看的说明（成功时含 pid）。
    public let detail: String
    /// 验收通道的日志路径（只有设了 `TSUMIGEYA_CAPTURE_STDIO` 时才有值）。
    public let capturePath: String?

    public static func success(
        pid: Int32, engine: String, capturePath: String? = nil
    ) -> SpawnOutcome {
        SpawnOutcome(ok: true, pid: pid, failure: nil,
                     detail: String(format: L10n.string("已启动 %@（pid %@）"), "\(engine)", "\(pid)"),
                     capturePath: capturePath)
    }

    public static func failure(_ failure: LaunchFailure) -> SpawnOutcome {
        SpawnOutcome(ok: false, pid: nil, failure: failure, detail: failure.message,
                     capturePath: nil)
    }
}

public enum Launcher {

    /// 执行一个启动计划。
    ///
    /// - Parameters:
    ///   - plan: 已构造好的计划（路径与参数都定好了）
    ///   - captureStdio: 验收通道。给了路径就把 stdout/stderr 写进该文件，
    ///     而不是 nullDevice。生产路径必须保持 nil。
    public static func launch(_ plan: LaunchPlan, captureStdio: String? = nil) -> SpawnOutcome {
        // 先查 cwd 再查 binary，顺序不能反：
        // 反过来会把「游戏目录被删」误报成「引擎没装」，导致用户去重装引擎。
        if let cwd = plan.cwd {
            var isDir: ObjCBool = false
            if !FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir) || !isDir.boolValue {
                return .failure(.gameFolderMissing(folder: cwd))
            }
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: plan.binary, isDirectory: &isDir),
              !isDir.boolValue else {
            return .failure(.engineBinaryMissing(binary: plan.binary))
        }
        guard FileManager.default.isExecutableFile(atPath: plan.binary) else {
            return .failure(.notExecutable(binary: plan.binary))
        }

        #if !os(macOS)
        return .failure(.unsupportedEngine(engine: plan.engine))
        #else
        // 组装 Process
        let process = Process()
        if plan.engine == "wine" {
            guard let prefix = plan.environment["WINEPREFIX"] else {
                return .failure(.spawnFailed(message: L10n.string("Wine 运行环境缺失。")))
            }
            do {
                try FileManager.default.createDirectory(atPath: (prefix as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                ManagedWineBackend.syncGraphicsDLLs(forBinary: plan.binary, prefix: prefix)
                try WineRuntime.prepareFonts(prefix: prefix)
                if let wineOptions = plan.wineOptions {
                    try WineRuntime.prepareConfigRegistry(prefix: prefix, options: wineOptions)
                }
                let status = URL(fileURLWithPath: prefix + ".exit")
                if FileManager.default.fileExists(atPath: status.path) { try FileManager.default.removeItem(at: status) }
                let phase = URL(fileURLWithPath: WineRuntime.phasePath(for: prefix))
                if FileManager.default.fileExists(atPath: phase.path) { try FileManager.default.removeItem(at: phase) }
            } catch { return .failure(.spawnFailed(message: String(format: L10n.string("无法准备 Wine 运行环境：%@"), "\(error.localizedDescription)"))) }
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [WineRuntime.supervisor, plan.binary] + plan.args
        } else {
            process.executableURL = URL(fileURLWithPath: plan.binary)
            process.arguments = plan.args
        }
        if let cwd = plan.cwd {
            process.currentDirectoryURL = URL(fileURLWithPath: cwd)
        }

        // stdio 全部接 nullDevice（见文件头）
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        // 验收通道：`TSUMIGEYA_CAPTURE_STDIO` 存在时把 stdout/stderr 重定向到该文件，
        // 而不是 nullDevice —— 接 nullDevice 时看不到任何输出，mkxp-z 卡在 Ruby 异常弹窗
        // 也会被误判为进程正常。生产路径永远用 nullDevice。
        //
        // 打开该变量时父进程退出后管道会断，只适合启动后立即观察的验收场景。
        var capturePath: String? = nil
        if let path = captureStdio ?? ProcessInfo.processInfo.environment["TSUMIGEYA_CAPTURE_STDIO"],
           !path.isEmpty {
            if FileManager.default.createFile(atPath: path, contents: nil),
               let handle = FileHandle(forWritingAtPath: path) {
                process.standardOutput = handle
                process.standardError = handle
                capturePath = path
            }
        }

        // 环境变量必须带上 HOME / PATH / USER（mkxp-z 找 SDL 配置、Ren'Py 找 python、
        // nwjs 读 ~/Library）。`Process` 默认继承父进程环境，这里不覆盖，只补 `LANG`：
        // 从 Finder 启动的 .app 里 LANG 常为空，而部分引擎依赖 UTF-8 locale。
        var env = ProcessInfo.processInfo.environment
        if env["LANG"] == nil || env["LANG"] == "" {
            env["LANG"] = "en_US.UTF-8"
        }
        env["TSUMIGEYA_LAUNCHED_BY"] = "native"
        let mergedEnv = env.merging(plan.environment) { _, value in value }

        // 生产路径且具备 `.app` 包时经 LaunchServices 拉起：直接 `Process` 启动 GUI 包内二进制
        // 会缺失前台交互调度与游戏模式，引发周期性掉帧；验收采集 stdout 时仍走 `Process`。
        #if canImport(AppKit)
        if capturePath == nil,
           plan.engine != "wine",
           let bundlePath = plan.appBundlePath {
            var bundleIsDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: bundlePath, isDirectory: &bundleIsDir),
               bundleIsDir.boolValue {
                return launchAppBundle(
                    at: bundlePath,
                    args: plan.args,
                    environment: mergedEnv,
                    engine: plan.engine
                )
            }
        }
        #endif

        process.environment = mergedEnv

        // 启动
        do {
            try process.run()
        } catch {
            return .failure(.spawnFailed(message: error.localizedDescription))
        }

        let pid = process.processIdentifier
        guard pid > 0 else {
            return .failure(.spawnFailed(message: L10n.string("进程没有拿到 pid")))
        }

        // 不要 wait：wait 会阻塞到游戏退出，等于启动器卡死。
        // 也不持强引用，`Process` 对象释放不影响子进程存活。

        return .success(pid: pid, engine: plan.engine, capturePath: capturePath)
        #endif
    }

    #if canImport(AppKit)
    private static func launchAppBundle(
        at bundlePath: String,
        args: [String],
        environment: [String: String],
        engine: String
    ) -> SpawnOutcome {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = true
        config.arguments = args
        config.environment = environment

        let sem = DispatchSemaphore(value: 0)
        let box = OSAllocatedUnfairLock<Result<Int32, LaunchFailure>?>(initialState: nil)
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: bundlePath),
            configuration: config
        ) { app, error in
            let value: Result<Int32, LaunchFailure>
            if let app, app.processIdentifier > 0 {
                value = .success(app.processIdentifier)
            } else if let error {
                value = .failure(.spawnFailed(message: error.localizedDescription))
            } else {
                value = .failure(.spawnFailed(message: L10n.string("进程没有拿到 pid")))
            }
            box.withLock { $0 = value }
            sem.signal()
        }

        guard sem.wait(timeout: .now() + 10) == .success,
              let result = box.withLock({ $0 }) else {
            return .failure(.spawnFailed(message: L10n.string("启动应用包超时")))
        }

        switch result {
        case .success(let pid):
            return .success(pid: pid, engine: engine, capturePath: nil)
        case .failure(let failure):
            return .failure(failure)
        }
    }
    #endif
}
