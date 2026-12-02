// 多语言版本检测（纯函数，唯一入口）。
// DLsite 上同一部作品常按语言分版本发（日文原版 / 简中汉化 / 英化），
// 用户同时收了两三个时目录名通常只差一个后缀，两种布局都存在：
// `傭兵の冒険/傭兵の冒険_CHN/Game.exe`（原版根下的子目录）、`苍蓝星` 与 `苍蓝星_EN` 并列（同级）。
// 不检测的话，用户可能以为自己开的是中文版、实际开的是日文原版，界面上又没有任何提示。
// 判据只认目录名，不读包内文件：
// 包内语言元数据各引擎格式不一（`Game.ini` 的 Title、`package.json` 的 locale、插件表），
// 而目录名后缀是发行商通行的约定，读取成本为零。认不出就返回 nil，不猜——猜错比没提示更糟，
// 用户会因为一句错误的「这是英文版」去找不存在的英文资源。
// 只认明确的语言后缀，不按「目录名里有没有中文」判：日文原名里也会出现汉字。
import Foundation

public enum LanguageVariant {

    /// 一个可识别的语言版本。
    public struct Detected: Sendable, Equatable {
        /// 版本所在目录。
        public let folder: String
        /// 该目录名的语言后缀（`_CHN` 等）；空串 = 原版目录。
        public let suffix: String
    }

    /// 语言后缀 → 语言代码。长后缀优先，否则 `_ENG` 会被 `_EN` 截断。
    /// 只收发行商实际会写的那些，没收录的一律当认不出。
    static let suffixTable: [(raw: String, language: String)] = [
        ("_CHS", "zh"), ("_CHT", "zh"), ("_CHN", "zh"),
        ("_SC", "zh"), ("_TC", "zh"), ("_CN", "zh"),
        ("_ENG", "en"), ("_EN", "en"),
        ("_JPN", "ja"), ("_JP", "ja"),
        ("_KO", "ko"), ("_KR", "ko"),
    ].sorted { $0.raw.count > $1.raw.count }

    /// 目录名尾部的语言后缀（大小写不敏感）。
    ///
    /// - Returns: `nil` = 这个名字没有语言后缀（绝大多数目录都这样）。
    public static func languageOf(folderName: String) -> (language: String, suffix: String)? {
        let upper = folderName.uppercased()
        for item in suffixTable where upper.hasSuffix(item.raw) {
            // 后缀前必须还有名字：`_EN` 这种纯后缀目录不是版本。
            guard folderName.count > item.raw.count else { continue }
            return (item.language, item.raw)
        }
        return nil
    }

    /// 去掉语言后缀后的名字（判断是不是同一个游戏的另一个版本）。
    /// 不处理 `艾妮希雅与契约纹…(Enishia and the Binding Brand)` 这类括号英文名：
    /// 那是同一份游戏的中英混排标题，按括号切会错认成两个版本。
    public static func baseName(of folderName: String) -> String {
        guard let hit = languageOf(folderName: folderName) else { return folderName }
        return String(folderName.dropLast(hit.suffix.count))
    }

    /// 找同一个游戏的其它语言版本，覆盖两种布局：
    /// 同级兄弟（`苍蓝星` 与 `苍蓝星_EN` 并列）、子目录（`傭兵の冒険` 下还有 `傭兵の冒険_CHN`）。
    /// 结果永远不含自己，所以点开自己时不会提示自己。
    ///
    /// - Parameters:
    ///   - gameFolder: 当前记录指向的游戏目录（`DetectPath.gameDirForFiles` 的结果）
    ///   - listDir: 注入用（单测传假实现）
    public static func siblings(
        of gameFolder: String,
        listDir: (String) -> [String] = { path in
            (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        },
        isDirectory: (String) -> Bool = { path in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
        }
    ) -> [Detected] {
        let folder = gameFolder.count > 1 && gameFolder.hasSuffix("/")
            ? String(gameFolder.dropLast()) : gameFolder
        let name = (folder as NSString).lastPathComponent
        guard !name.isEmpty else { return [] }
        let parent = (folder as NSString).deletingLastPathComponent
        guard !parent.isEmpty, parent != folder else { return [] }

        let base = baseName(of: name)
        var seen: Set<String> = [folder]
        var found: [Detected] = []

        func consider(_ childName: String, under parentPath: String) {
            guard childName != name, let hit = languageOf(folderName: childName) else { return }
            guard baseName(of: childName) == base else { return }
            let path = parentPath == "/" ? "/" + childName : parentPath + "/" + childName
            guard seen.insert(path).inserted, isDirectory(path) else { return }
            found.append(Detected(folder: path, suffix: hit.suffix))
        }

        // ① 同级兄弟
        for child in listDir(parent).sorted() { consider(child, under: parent) }

        // ② 自己就藏在原版的子目录里
        for child in listDir(folder).sorted() { consider(child, under: folder) }

        return found.sorted { $0.folder < $1.folder }
    }

    /// 当前目录的语言相对用户偏好算不算「非偏好」。判据是先看首选语言、再看次选，
    /// 都不是才算非偏好。
    /// 目录名没有语言后缀时一律不算非偏好、不提示：绝大部分作品根本不带语言后缀，
    /// 对它们提示纯属噪音。
    ///
    /// - Parameters:
    ///   - suffix: 当前目录名的语言后缀（空串 = 原版目录 / 未知）
    ///   - preferred: `preferredLanguage` 设置值
    ///   - fallback: `fallbackLanguage` 设置值
    public static func isNonPreferred(
        suffix: String, preferred: String, fallback: String
    ) -> Bool {
        guard !suffix.isEmpty else { return false }
        guard let hit = languageOf(folderName: "x" + suffix) else { return false }
        let lang = hit.language
        if preferred == "none" && fallback == "none" { return false }
        if lang == preferred { return false }
        if lang == fallback { return false }
        return true
    }

    /// 目录名里那个语言后缀对应的界面名（给提示文案用）。
    ///
    /// 认不出时原样返回目录名 —— 文案里绝不能出现空串。
    public static func languageName(of folderName: String) -> String {
        guard let hit = languageOf(folderName: folderName) else { return folderName }
        switch hit.language {
        case "zh": return L10n.string("简体中文")
        case "ja": return L10n.string("日文")
        case "en": return L10n.string("英文")
        case "ko": return L10n.string("韩文")
        default: return hit.suffix
        }
    }

    /// 「这个游戏当前跑的是非偏好语言版本吗」——给界面直接用的入口。
    ///
    /// - Returns: `nil` = 目录名认不出语言（不提示）；否则表示是否与用户偏好不一致。
    public static func preferenceMismatch(
        gameFolder: String,
        preferred: String,
        fallback: String
    ) -> Bool? {
        let folder = gameFolder.count > 1 && gameFolder.hasSuffix("/")
            ? String(gameFolder.dropLast()) : gameFolder
        let name = (folder as NSString).lastPathComponent
        guard let own = languageOf(folderName: name) else { return nil }
        return isNonPreferred(suffix: own.suffix, preferred: preferred, fallback: fallback)
    }
}
