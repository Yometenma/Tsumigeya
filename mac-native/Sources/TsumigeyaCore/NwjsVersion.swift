// NW.js 版本目录解析：按已选原值 → 补 `v` 前缀 → Semver 最新已装版本回落。
import Foundation

public enum NwjsVersion {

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
