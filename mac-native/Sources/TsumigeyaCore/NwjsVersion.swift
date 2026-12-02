// NW.js 的版本目录解析。
//
// `gameArgs.version` 与磁盘上的真实目录名可能不一致：用户没选版本时 manifest 的默认值是空串，
// 上游的兜底值是不带 `v` 的 `0.106.1`，而 `deps` 下的真实目录名是带 `v` 的 `v0.106.1`。
// 直接拼路径会得到不存在的路径，启动时点了没反应（不报错、不提示）。
//
// 所以版本名必须归一成带 `v` 的形态；这段是纯逻辑，单独放在 `reconcileVersionArgs`。
import Foundation

public enum NwjsVersion {

    /// 解析出该用的版本目录名（带 `v` 的真实目录名）。
    ///
    /// 判据（按优先级）：
    /// ① 用户选的那个（若真实存在于磁盘）
    /// ② 用户选的是不带 `v` 的形式 → 补 `v` 再试
    /// ③ 都没命中 → 取版本号最大的（用 `Semver.compareVersions`，不是字符串排序）
    ///
    /// - Parameter current: 用户当前选的值（可能为空、可能不带 `v`）
    /// - Returns: 真实目录名；`deps/version` 下没有任何版本时返回 nil
    public static func resolve(
        dataDir: String,
        current: String?,
        fileManager: FileManager = .default
    ) -> String? {
        let versionsDir = BinaryPaths.nwjsVersionsDir(dataDir)
        guard let entries = try? fileManager.contentsOfDirectory(atPath: versionsDir) else {
            return nil
        }

        // 只保留目录（`deps/version` 下可能有残留文件）
        let dirs = entries.filter { name in
            var isDir: ObjCBool = false
            let full = (versionsDir as NSString).appendingPathComponent(name)
            return fileManager.fileExists(atPath: full, isDirectory: &isDir) && isDir.boolValue
        }

        // ① 用户选的（若真实存在）
        if let current, !current.isEmpty, dirs.contains(current) {
            return current
        }

        // ② 「不带 v」→ 补 v
        if let current, !current.isEmpty, !current.hasPrefix("v") {
            let withV = "v" + current
            if dirs.contains(withV) { return withV }
        }

        // ③ 都没命中 → 版本号最大的。
        // 必须用 semver 比较而不是字符串排序：字符串排序会把 `v0.90.0` 排在 `v0.106.1` 之后，
        // 「最新版本」判错就会启动旧运行时。
        guard !dirs.isEmpty else { return nil }
        return dirs.max { compareVersions($0, $1) < 0 }
    }

    /// 列出所有可用版本（按版本号升序）。
    /// 供界面的版本选择器显示已装版本与当前选择。
    public static func availableVersions(
        dataDir: String, fileManager: FileManager = .default
    ) -> [String] {
        let versionsDir = BinaryPaths.nwjsVersionsDir(dataDir)
        guard let entries = try? fileManager.contentsOfDirectory(atPath: versionsDir) else {
            return []
        }
        return entries
            .filter { name in
                var isDir: ObjCBool = false
                let full = (versionsDir as NSString).appendingPathComponent(name)
                return fileManager.fileExists(atPath: full, isDirectory: &isDir) && isDir.boolValue
            }
            .sorted { compareVersions($0, $1) < 0 }
    }
}
