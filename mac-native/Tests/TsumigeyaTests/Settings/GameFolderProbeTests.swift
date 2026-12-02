import Foundation
import Testing
@testable import TsumigeyaCore

@Suite("详情页目录事实（存在性 + 语言版本）")
struct GameFolderProbeTests {
    /// 两种真实布局的假文件系统：同级兄弟 + 子目录。
    private let children: [String: [String]] = [
        "/games": ["苍蓝星", "苍蓝星_EN", "傭兵の冒険"],
        "/games/苍蓝星": ["Game.exe"],
        "/games/苍蓝星_EN": ["Game.exe"],
        "/games/傭兵の冒険": ["傭兵の冒険_CHN", "Game.exe"],
    ]
    private var list: @Sendable (String) -> [String] { { self.children[$0] ?? [] } }
    private var isDir: @Sendable (String) -> Bool { { path in
        ["/games/苍蓝星", "/games/苍蓝星_EN", "/games/傭兵の冒険",
         "/games/傭兵の冒険/傭兵の冒険_CHN"].contains(path)
    } }

    /// 一次算完「在不在 + 其它语言版本 + 偏好判定」，界面因此不用在绘制期间扫盘。
    @Test("存在目录一次算出语言版本与偏好判定")
    func existingFolder() {
        let facts = GameFolderProbe.facts(
            gamePath: "/games/苍蓝星/Game.exe", preferred: "zh", fallback: "ja",
            listDir: list, isDirectory: isDir)
        #expect(facts.folder == "/games/苍蓝星")
        #expect(facts.exists)
        #expect(facts.siblings.map(\.folder) == ["/games/苍蓝星_EN"])
        // 目录名没有后缀 → 认不出语言 → 不提示（与 `LanguageVariant` 既有语义一致）
        #expect(facts.preferenceMismatch == nil)
    }

    /// 当前这一版带非偏好后缀时，判定要跟着变；这是 `body` 里那句提示的唯一开关。
    @Test("非偏好语言版本被判为需要提示")
    func nonPreferredVersion() {
        let facts = GameFolderProbe.facts(
            gamePath: "/games/苍蓝星_EN/Game.exe", preferred: "zh", fallback: "ja",
            listDir: list, isDirectory: isDir)
        #expect(facts.exists)
        #expect(facts.preferenceMismatch == true)
        // ⚠️ `LanguageVariant.siblings` 只列**带语言后缀**的目录，
        //    所以从 `_EN` 出发时原版（无后缀）不会被列进来 —— 这是既有语义，不改。
        #expect(facts.siblings.isEmpty)
    }

    /// `gameDirForFiles` 的 `.app` 分支要照旧生效：探测点是包自己。
    @Test("app 包的目录事实取包自己")
    func appBundle() {
        let facts = GameFolderProbe.facts(
            gamePath: "/games/苍蓝星.app", preferred: "zh", fallback: "ja",
            listDir: list, isDirectory: { $0 == "/games/苍蓝星.app" })
        #expect(facts.folder == "/games/苍蓝星.app")
        #expect(facts.exists)
    }

    /// ⚠️ 目录不在时**不列**语言版本，也不给偏好判定：
    ///    这时界面该说的是「请重新定位」，在缺失目录旁边列版本是噪音。
    @Test("目录不存在时不给语言版本事实")
    func missingFolder() {
        let facts = GameFolderProbe.facts(
            gamePath: "/games/已删除/Game.exe", preferred: "zh", fallback: "ja",
            listDir: list, isDirectory: isDir)
        #expect(!facts.exists)
        #expect(facts.siblings.isEmpty)
        #expect(facts.preferenceMismatch == nil)
    }

    /// 子目录布局照样能算出来（真实发行商的两种排布之一）。
    @Test("子目录里的语言版本")
    func nestedVersion() {
        let facts = GameFolderProbe.facts(
            gamePath: "/games/傭兵の冒険/Game.exe", preferred: "zh", fallback: "ja",
            listDir: list, isDirectory: isDir)
        #expect(facts.siblings.map(\.folder) == ["/games/傭兵の冒険/傭兵の冒険_CHN"])
        #expect(facts.preferenceMismatch == nil)
    }
}
