// 进程存活检查与游戏停止。
//
// `Launcher` 只负责把游戏拉起来（一次性动作），这里负责它是否还在以及如何停掉
// （长期状态，会被反复查询）。混在一起会让 `Launcher` 持有全局状态。
import Foundation

public struct RunningProcesses: Sendable {

    public init() {}

    /// 进程是否还活着。
    ///
    /// 用 `kill(pid, 0)` 而不是 `ps`：后者要 fork 进程，而这里每个 UI 刷新周期都可能调用。
    /// `kill(pid, 0)` 不发信号，只做存在性与权限检查。
    ///
    /// 已知误判：进程退出后 PID 可能被复用，此时仍返回 0。更准的做法是比较启动时间，
    /// 未实现；后果仅是显示「运行中」但点停止无反应。
    public func isAlive(pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0
    }

    /// 停止一个进程（两段式）。
    ///
    /// 先 SIGTERM 让游戏有机会存档与清理，等待超时后再 SIGKILL。
    ///
    /// 等待上限 5 秒：正常游戏收到 TERM 后 1 秒内退出，5 秒足以覆盖慢速写盘，
    /// 再长会让用户觉得「点了停止没反应」。
    ///
    /// - Returns: 是否成功停止（已经不在也算成功）
    @discardableResult
    public func terminate(pid: Int32, graceSeconds: Double = 5.0) -> Bool {
        guard isAlive(pid: pid) else { return true }

        kill(pid, SIGTERM)

        // 轮询等待（不用 waitpid：本进程已不是它的父进程）
        let deadline = Date().addingTimeInterval(graceSeconds)
        while Date() < deadline {
            if !isAlive(pid: pid) { return true }
            Thread.sleep(forTimeInterval: 0.15)
        }

        // 还没退 → 强杀
        kill(pid, SIGKILL)
        // 再等一下确认（SIGKILL 是同步的，但进程回收有微小时延）
        for _ in 0..<10 {
            if !isAlive(pid: pid) { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return !isAlive(pid: pid)
    }
}
