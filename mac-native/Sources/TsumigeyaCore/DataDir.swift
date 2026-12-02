// 数据目录解析。
//
// 优先级顺序不能变：环境变量 > macOS 默认 > 回退（环境变量优先用于开发隔离）。
// 默认路径是 `~/Library/Application Support/Tsumigeya`，不从 Bundle 名推导：
// 改 productName 会让数据目录跟着漂，所以这里显式决定。
// 不迁移旧的 `Xenolauncher` 目录：迁移要在代码里永久留下旧目录字符串，
// 且只能搬索引、搬不动存档本体。
// 目录不可用时降级到 `~/Library/Caches/Tsumigeya`：先建再验，
// 并必须把「降级了」告知调用方，而不是静默改路径。
import Foundation

/// 数据目录解析结果。
///
/// `warning` 非空表示发生了降级，UI 必须告诉用户：
/// 静默降级会让人以为数据在 A、实际在 B，出问题时找不到。
public struct DataDirResolution: Sendable {
    public let path: String
    public let source: Source
    public let warning: DataDirWarning?

    public enum Source: String, Sendable {
        case environment
        case userDefault
        case fallback
    }

    public struct DataDirWarning: Sendable {
        public let requested: String
        public let switchedTo: String
        public let code: String
    }
}

public enum DataDir {

    /// 应用目录名。显式常量，不从 Bundle 名推导。
    public static let appFolderName = "Tsumigeya"

    /// 解析数据目录，并按需创建。
    ///
    /// - Parameters:
    ///   - environment: 注入用（测试传自己的字典，生产传 `ProcessInfo.processInfo.environment`）
    ///   - homeDirectory: 注入用（测试传临时目录）
    public static func resolve(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        fileManager: FileManager = .default
    ) -> DataDirResolution {

        // ---- 1. 环境变量优先（开发隔离）----
        if let raw = environment["TSUMIGEYA_DATA_DIR"],
           !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let expanded = (raw as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded)
            if ensureDirectory(url, fileManager: fileManager) {
                return DataDirResolution(path: url.path, source: .environment, warning: nil)
            }
            // 显式指定的目录建不出来 → 不静默降级到别处，直接报出来。
            // 开发隔离失效比走错目录更难查。
            let fallback = defaultURL(home: homeDirectory).path
            _ = ensureDirectory(URL(fileURLWithPath: fallback), fileManager: fileManager)
            return DataDirResolution(
                path: fallback,
                source: .fallback,
                warning: .init(requested: url.path, switchedTo: fallback,
                               code: "envDirUnavailable")
            )
        }

        // ---- 2. mac 默认：~/Library/Application Support/Tsumigeya ----
        let preferred = defaultURL(home: homeDirectory)
        if ensureDirectory(preferred, fileManager: fileManager) {
            return DataDirResolution(path: preferred.path, source: .userDefault, warning: nil)
        }

        // 降级到 `~/Library/Caches/Tsumigeya`。用 Caches 而不是临时目录：
        // 它至少比 /tmp 存得久，且这条路径本身已是异常分支，目标只是别崩、别丢数据。
        let fallback = homeDirectory
            .appendingPathComponent("Library/Caches", isDirectory: true)
            .appendingPathComponent(appFolderName, isDirectory: true)
        _ = ensureDirectory(fallback, fileManager: fileManager)

        return DataDirResolution(
            path: fallback.path,
            source: .fallback,
            warning: .init(requested: preferred.path, switchedTo: fallback.path,
                           code: "userDefaultUnavailable")
        )
    }

    /// 默认数据目录 URL（不创建）。
    public static func defaultURL(home: URL) -> URL {
        home
            .appendingPathComponent("Library/Application Support", isDirectory: true)
            .appendingPathComponent(appFolderName, isDirectory: true)
    }

    /// 建目录（含中间层）。已存在时返回 true。
    @discardableResult
    public static func ensureDirectory(_ url: URL, fileManager: FileManager = .default) -> Bool {
        var isDir: ObjCBool = false
        if fileManager.fileExists(atPath: url.path, isDirectory: &isDir) {
            return isDir.boolValue
        }
        do {
            try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            return true
        } catch {
            return false
        }
    }
}
