import Foundation

public struct RunningProcesses: Sendable {

    public init() {}

    /// 用 `kill(pid, 0)` 轻量检查进程存活，避免周期轮询 fork `ps`。
    public func isAlive(pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0
    }

    /// 先发 SIGTERM 等待退出，超时后 SIGKILL。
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
