import Foundation
import Testing
@testable import TsumigeyaCore

@Suite("多语言版本检测")
struct LanguageVariantTests {

    /// 目录名尾部的语言后缀：长后缀优先，纯后缀目录不算版本。
    @Test("识别目录名上的语言后缀")
    func suffixRecognition() {
        #expect(LanguageVariant.languageOf(folderName: "傭兵の冒険_CHN")?.language == "zh")
        #expect(LanguageVariant.languageOf(folderName: "苍蓝星_EN")?.language == "en")
        // ⚠️ `_ENG` 必须比 `_EN` 先匹配，否则会被截成 `_EN` 剩一个 G。
        #expect(LanguageVariant.languageOf(folderName: "Game_ENG")?.language == "en")
        // 大小写不敏感
        #expect(LanguageVariant.languageOf(folderName: "Game_chn")?.language == "zh")
        // 没有后缀 → nil（绝大多数目录）
        #expect(LanguageVariant.languageOf(folderName: "傭兵の冒険") == nil)
        // 纯后缀目录不是版本
        #expect(LanguageVariant.languageOf(folderName: "_EN") == nil)
        // 日文原名里的汉字不能被当成语言
        #expect(LanguageVariant.languageOf(folderName: "魔法少女セレスフォニア") == nil)
    }

    /// 去后缀后再比，才知道「是不是同一个作品的另一个版本」。
    @Test("去后缀得到作品基名")
    func baseName() {
        #expect(LanguageVariant.baseName(of: "傭兵の冒険_CHN") == "傭兵の冒険")
        #expect(LanguageVariant.baseName(of: "苍蓝星_EN") == "苍蓝星")
        #expect(LanguageVariant.baseName(of: "苍蓝星") == "苍蓝星")
        // 中英混排是**同一份**游戏，不是两个版本
        #expect(LanguageVariant.baseName(of: "艾妮希雅与契约纹 ～马蹄大街的娇弱圣女～(Enishia and the Binding Brand)")
                == "艾妮希雅与契约纹 ～马蹄大街的娇弱圣女～(Enishia and the Binding Brand)")
    }

    /// 两种真实布局都要找得到，且永远不含自己。
    @Test("找同作品的其它语言版本")
    func siblings() {
        let children: [String: [String]] = [
            "/games": ["傭兵の冒険", "苍蓝星", "苍蓝星_EN", "无关作品"],
            "/games/傭兵の冒険": ["傭兵の冒険_CHN", "说明.txt"],
            "/games/苍蓝星": ["Game.exe"],
            "/games/苍蓝星_EN": ["Game.exe"],
            "/games/无关作品": ["Game.exe"],
        ]
        let list: (String) -> [String] = { children[$0] ?? [] }
        let isDir: (String) -> Bool = { path in
            path == "/games/苍蓝星_EN" || path == "/games/傭兵の冒険/傭兵の冒険_CHN"
        }

        // ① 同级兄弟：从原版找英文版
        let fromOriginal = LanguageVariant.siblings(
            of: "/games/苍蓝星", listDir: list, isDirectory: isDir)
        #expect(fromOriginal.map(\.folder) == ["/games/苍蓝星_EN"])
        #expect(fromOriginal.first?.suffix == "_EN")

        // ② 子目录：从原版找藏在自己下面的中文版
        let nested = LanguageVariant.siblings(
            of: "/games/傭兵の冒険", listDir: list, isDirectory: isDir)
        #expect(nested.map(\.folder) == ["/games/傭兵の冒険/傭兵の冒険_CHN"])

        // ③ 不含自己：从英文版出发不会把自己列出来
        let fromEn = LanguageVariant.siblings(
            of: "/games/苍蓝星_EN", listDir: list, isDirectory: isDir)
        #expect(!fromEn.contains { $0.folder == "/games/苍蓝星_EN" })

        // ④ 无关作品不会被算进来（基名不同）
        #expect(!nested.contains { $0.folder.contains("无关作品") })
    }

    /// 偏好判定：首选与次选都算「合意」，认不出语言时不提示。
    @Test("偏好语言判定")
    func preference() {
        // 中文版 + 首选 zh → 合意
        #expect(LanguageVariant.isNonPreferred(suffix: "_CHN", preferred: "zh", fallback: "ja") == false)
        // 日文版 + 次选 ja → 合意
        #expect(LanguageVariant.isNonPreferred(suffix: "_JP", preferred: "zh", fallback: "ja") == false)
        // 英文版 + 都不匹配 → 非偏好
        #expect(LanguageVariant.isNonPreferred(suffix: "_EN", preferred: "zh", fallback: "ja") == true)
        // 两个偏好都关掉 → 不判非偏好
        #expect(LanguageVariant.isNonPreferred(suffix: "_EN", preferred: "none", fallback: "none") == false)
        // 没有后缀 → 不算非偏好（这是绝大多数作品）
        #expect(LanguageVariant.isNonPreferred(suffix: "", preferred: "zh", fallback: "ja") == false)

        // 入口：认不出的目录返回 nil
        #expect(LanguageVariant.preferenceMismatch(
            gameFolder: "/games/魔法少女", preferred: "zh", fallback: "ja") == nil)
        #expect(LanguageVariant.preferenceMismatch(
            gameFolder: "/games/苍蓝星_EN", preferred: "zh", fallback: "ja") == true)
        #expect(LanguageVariant.preferenceMismatch(
            gameFolder: "/games/苍蓝星_EN", preferred: "en", fallback: "ja") == false)
    }
}

// MARK: - 真实目录（只在装机环境跑，没有就跳过）

@Suite("多语言版本：真实目录")
struct LanguageVariantRealTests {
    /// 实测布局：`傭兵の冒険/傭兵の冒険_CHN/` —— 原版根下的子目录。
    ///
    /// ⚠️ 目录不存在就**直接返回**（跳过），不把断言写成「没跑的也算通过」：
    ///    这条的价值是「真实发行商目录名能被认出」，在别人的机器上没意义。
    @Test("真实游戏库里的语言后缀版本能被认出")
    func realLibrary() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let original = home + "/games/傭兵の冒険"
        let chinese = original + "/傭兵の冒険_CHN"
        guard FileManager.default.fileExists(atPath: chinese) else { return }

        let found = LanguageVariant.siblings(of: original)
        #expect(found.contains { $0.folder == chinese },
                "真实目录里没找到：\(found.map(\.folder))")

        #expect(LanguageVariant.languageName(of: "傭兵の冒険_CHN") == "简体中文")
        #expect(LanguageVariant.preferenceMismatch(
            gameFolder: chinese, preferred: "zh", fallback: "ja") == false)
        #expect(LanguageVariant.preferenceMismatch(
            gameFolder: chinese, preferred: "en", fallback: "ja") == true)
    }
}
