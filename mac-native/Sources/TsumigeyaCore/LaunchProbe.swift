// 启动后的「真的跑起来了吗」判定。
// 「进程还在」是必要不充分条件：mkxp-z 遇到脚本异常不退出，而是弹错误框等人点确定，
// 进程因此活着（例如缺 kernel32 的 Windows 专用脚本），看起来启动成功、实际卡死。
// 判据按可靠性排序：窗口存在 > CPU 时间在增长 > 日志有正常启动特征 > 进程存在。
// 日志判据要求能看到 stdout/stderr，而生产启动路径把 stdio 接到 nullDevice，
// 所以这里单独再探一次，不改启动器的语义。
import Foundation
import CoreGraphics

/// 一次「真的跑起来了吗」探测的结果。
public enum RuntimeVerdict: Sendable, Equatable {
    /// 进程活着，且没看到异常特征 → 认为正常。
    case running(windowCount: Int, evidence: String)
    /// 进程活着，但看到 Ruby/引擎异常 → 实际是失败的。
    case stalled(error: String)
    /// 进程已退出。
    case exited
    /// 证据不足（SSH 会话限制、看不到窗口等）。
    case unknown(reason: String)
}

public enum LaunchProbe {

    /// 判定某个引擎进程的实际运行状态。
    /// 判据（按可靠性排序）：① 窗口存在（过了初始化）② CPU 时间在增长（在跑主循环，不是卡在错误框）
    /// ③ 日志有正常启动特征 ④ 进程存在（最弱，只排「已退出」）。
    /// - Parameter cpuSampleInterval: 采两次 CPU 时间的间隔（秒）
    public static func verdict(
        pid: Int32,
        engine: String,
        gameFolder: String,
        logPath: String? = nil,
        cpuSampleInterval: Double = 1.2
    ) -> RuntimeVerdict {
        // ④ 最弱：进程还在吗
        guard kill(pid, 0) == 0 else { return .exited }

        // ① 硬证据：有没有窗口
        let windowCount = countWindows(ofPID: pid)
        if windowCount > 0 {
            return .running(windowCount: windowCount, evidence: String(format: L10n.string("窗口 %@ 个"), "\(windowCount)"))
        }

        // ② 次硬：CPU 时间有没有在增长。卡在错误弹窗的进程只是在等用户点确定，CPU 不涨；
        // 正常跑主循环的进程每帧都要渲染，CPU 必涨。
        let cpuBefore = cpuTimeNanos(pid: pid)
        Thread.sleep(forTimeInterval: cpuSampleInterval)
        let cpuAfter = cpuTimeNanos(pid: pid)

        if let before = cpuBefore, let after = cpuAfter {
            let delta = after - before
            // 阈值 20ms：1.2 秒里连 20ms CPU 都没用掉，说明它基本没在动
            // （渲染一帧就要几毫秒，正常游戏在 1.2 秒里会用掉几百 ms）
            if delta > 20_000_000 {
                return .running(
                    windowCount: 0,
                    evidence: String(format: L10n.string("CPU 在增长（%@ms / %@s）"), "\(delta / 1_000_000)", "\(cpuSampleInterval)"))
            }
            // CPU 完全不涨 → 大概率卡在弹窗上
            if delta <= 1_000_000 {
                // 再看看日志有没有错误特征，有就报 stalled
                if let logPath, let text = try? String(contentsOfFile: logPath, encoding: .utf8),
                   let error = extractFatalError(from: text, engine: engine) {
                    return .stalled(error: error)
                }
                return .unknown(reason: L10n.string("进程活着但 CPU 几乎不动（可能卡在错误弹窗上）"))
            }
        }

        // ③ 次之：日志证据
        if let logPath, let text = try? String(contentsOfFile: logPath, encoding: .utf8) {
            if let error = extractFatalError(from: text, engine: engine) {
                return .stalled(error: error)
            }
            if let evidence = normalStartEvidence(from: text, engine: engine) {
                return .running(windowCount: 0, evidence: evidence)
            }
        }

        // 都没有 → 证据不足
        return .unknown(reason: L10n.string("看不到窗口，也没有日志/CPU 证据（可能是 SSH 会话限制）"))
    }

    /// 读进程累计 CPU 时间（纳秒）。读不到返回 nil。
    ///
    /// 用 `ps -o time=` 的输出解析 —— 比直接调 libproc 简单且不依赖私有 API。
    public static func cpuTimeNanos(pid: Int32) -> UInt64? {
        #if os(macOS)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-p", String(pid), "-o", "time="]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do { try proc.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard let raw = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        return parsePsTime(raw)
        #else
        return nil
        #endif
    }

    /// 解析 `ps -o time=` 的格式：`MM:SS.ss` / `HH:MM:SS` / `DD-HH:MM:SS`。
    static func parsePsTime(_ raw: String) -> UInt64? {
        // 可能有 "0:00.87" / "00:01:23" / "1-02:03:04"
        var text = raw
        var days: UInt64 = 0
        if let dash = text.firstIndex(of: "-") {
            days = UInt64(text[text.startIndex..<dash]) ?? 0
            text = String(text[text.index(after: dash)...])
        }
        let parts = text.split(separator: ":").map(String.init)
        guard !parts.isEmpty else { return nil }

        var seconds: Double = 0
        if parts.count == 1 {
            seconds = Double(parts[0]) ?? 0
        } else if parts.count == 2 {
            seconds = (Double(parts[0]) ?? 0) * 60 + (Double(parts[1]) ?? 0)
        } else if parts.count == 3 {
            seconds = (Double(parts[0]) ?? 0) * 3600
                + (Double(parts[1]) ?? 0) * 60
                + (Double(parts[2]) ?? 0)
        }
        let totalSeconds = seconds + Double(days) * 86400
        return UInt64(totalSeconds * 1_000_000_000)
    }

    /// 从日志里找「正常启动」的证据。
    /// mkxp-z 启动横幅里有 `RGSS version …` / `Backend …`，走到 `Path cache completed.` 说明
    /// 脚本层初始化完成、正在进主循环。NW.js 侧日志噪声大，只排除 `Cannot open … app.nw` 类致命错误，
    /// 判不出来时归 unknown。
    public static func normalStartEvidence(from text: String, engine: String) -> String? {
        switch engine {
        case "mkxpz":
            if text.contains("Path cache completed") {
                return L10n.string("日志显示 Path cache completed（脚本层初始化完成）")
            }
            if text.contains("RGSS version") {
                return L10n.string("日志显示 RGSS version 已识别")
            }
            return nil
        default:
            return nil
        }
    }

    // MARK: - 窗口统计

    /// 统计某个进程拥有的窗口数。用 `CGWindowListCopyWindowInfo`，不需要辅助功能权限
    /// （`System Events` 的 AppleScript 在 SSH 里会报 assistive access 拒绝）。
    /// 无图形会话里列表可能为空，那是环境限制，窗口数 0 不能直接判失败。
    public static func countWindows(ofPID pid: Int32) -> Int {
        #if os(macOS)
        guard let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: AnyObject]] else {
            return 0
        }
        var count = 0
        for info in list {
            guard let owner = info[kCGWindowOwnerPID as String] as? Int32,
                  owner == pid else { continue }
            // 只算「真的有内容」的窗口（layer 0 = 普通应用窗口）
            if let layer = info[kCGWindowLayer as String] as? Int, layer == 0 {
                count += 1
            }
        }
        return count
        #else
        return 0
        #endif
    }

    // MARK: - 日志分析

    /// 从日志文本里提取致命错误（没有就返回 nil）。
    /// mkxp-z 的 Ruby 异常形如 `` `initialize': Failed loading … (RuntimeError) `` 加 `from 002:…`。
    /// 正常启动也会出现 `ERROR:` 开头的 Chromium 日志（Keychain lookup failed /
    /// SharedImageManager::ProduceOverlay / Invalid mailbox），那些不影响游戏运行，不能当致命错误。
    public static func extractFatalError(from text: String, engine: String) -> String? {
        let lines = text.components(separatedBy: .newlines)

        switch engine {
        case "mkxpz":
            // 找 Ruby 异常的两行组合
            for (i, line) in lines.enumerated() {
                // 特征 1：`Failed loading` + `dlopen`
                if line.contains("Failed loading"), line.contains("dlopen") {
                    // 带上下一行的 from 调用栈，便于定位
                    var detail = line.trimmingCharacters(in: .whitespaces)
                    if i + 1 < lines.count, lines[i + 1].contains("from") {
                        detail += "\n" + lines[i + 1].trimmingCharacters(in: .whitespaces)
                    }
                    return detail
                }
                // 特征 2：明确的 RuntimeError / NoMethodError 等 Ruby 致命异常
                for token in ["RuntimeError", "NoMethodError", "LoadError",
                              "SyntaxError", "NameError"] {
                    if line.contains(token), line.contains(":") {
                        return line.trimmingCharacters(in: .whitespaces)
                    }
                }
            }
            return nil

        default:
            // 其他引擎：暂时只找最明显的「FATAL」/「cannot open」类特征
            for line in lines {
                if line.contains("FATAL") || line.contains("could not be loaded") {
                    return line.trimmingCharacters(in: .whitespaces)
                }
            }
            return nil
        }
    }
}
