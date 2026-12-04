// 详情页目录扫描（供后台 .task 一次性计算，避免在 SwiftUI body 内同步扫盘）。
import Foundation

public struct GameFolderFacts: Sendable, Equatable {
    public var folder: String
    public var exists: Bool
    public var siblings: [LanguageVariant.Detected]
    /// `nil` 表示目录名无法识别语言或目录不存在（不提示）；`false` 表示符合偏好。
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
