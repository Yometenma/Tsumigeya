// 详情页要用的「一次目录扫描就能得出的事实」：目录还在不在、同一作品的其它语言版本。
//
// ===== 为什么必须一次算完再缓存 =====
//
// 详情页的 `body` 会在它读到的那些 `AppStore` / `GameDetailLookup` 状态变化时重算
// （运行状态轮询、搜索框输入、资料刷新…）。
// 把 `contentsOfDirectory` / `fileExists` 留在 `body` 里，等于每次重绘都在主线程扫一遍磁盘。
//
// 所以判据抽到这里：调用方在 `.task` 里用后台线程算一次，`body` 只读结果。
//
// ⚠️ 判据本身仍是 `LanguageVariant`（纯函数、有单测）；这里只负责
//    「对某个 gamePath 把两件事一起算出来」，不引入第二套语言判定规则。
import Foundation

/// 一个游戏目录的静态事实（详情页缓存用）。
public struct GameFolderFacts: Sendable, Equatable {
    /// 记录指向的游戏目录（`DetectPath.gameDirForFiles` 的结果）。
    public var folder: String
    /// 目录是否还在（不在时界面提示「重新定位」）。
    public var exists: Bool
    /// 同一作品的其它语言版本；目录不在时为空。
    public var siblings: [LanguageVariant.Detected]
    /// 当前版本相对偏好语言是否「不是首选也不是次选」。
    ///
    /// `nil` = 目录名认不出语言（**不提示**）；`false` = 就是偏好语言之一。
    /// 目录不在时同样是 `nil` —— 那时该显示的是「重新定位」，不是语言提示。
    public var preferenceMismatch: Bool?

    public init(
        folder: String,
        exists: Bool,
        siblings: [LanguageVariant.Detected] = [],
        preferenceMismatch: Bool? = nil
    ) {
        self.folder = folder
        self.exists = exists
        self.siblings = siblings
        self.preferenceMismatch = preferenceMismatch
    }
}

public enum GameFolderProbe {

    /// 一次算出目录存在性与语言版本事实。
    ///
    /// ⚠️ 注入参数标成 `@Sendable`：这个函数是在 `Task.detached` 里跑的，
    ///    默认实现不做任何捕获，标清楚才不会让调用方以为可以传进带状态的对象。
    ///
    /// - Parameters:
    ///   - gamePath: 记录里的 `gamePath`（可执行文件或 `.app` 包）
    ///   - preferred: `preferredLanguage` 设置值
    ///   - fallback: `fallbackLanguage` 设置值
    ///   - listDir: 注入用（单测传假实现）
    ///   - isDirectory: 注入用（单测传假实现）
    public static func facts(
        gamePath: String,
        preferred: String,
        fallback: String,
        listDir: @Sendable (String) -> [String] = { path in
            (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        },
        isDirectory: @Sendable (String) -> Bool = { path in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
        }
    ) -> GameFolderFacts {
        let folder = DetectPath.gameDirForFiles(gamePath)
        // 目录都不在了就别再列父目录：这时界面该说的是「重新定位」，
        // 而不是在缺失目录旁边列一堆「另一个语言版本」。
        guard isDirectory(folder) else {
            return GameFolderFacts(folder: folder, exists: false)
        }
        return GameFolderFacts(
            folder: folder,
            exists: true,
            siblings: LanguageVariant.siblings(of: folder, listDir: listDir, isDirectory: isDirectory),
            preferenceMismatch: LanguageVariant.preferenceMismatch(
                gameFolder: folder, preferred: preferred, fallback: fallback))
    }
}
