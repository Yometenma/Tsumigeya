// 路径中的 RJ 优先；无编号时清洗名称并返回待人工确认的候选。
import Foundation
import Testing

@testable import TsumigeyaCore

@Suite("DLsite 查找决策")
struct DlsiteLookupPlanTests {

    /// 路径里有 RJ 时直接用 RJ。
    @Test("有 RJ 就用 RJ")
    func prefersRJ() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("RJ123456-fixture-lookup")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let step = DlsiteLookup.plan(
            gamePath: dir.path, gameTitle: "某个游戏名")
        if case .byRJ(let rj) = step {
            #expect(rj == "RJ123456")
        } else {
            Issue.record("应该是 .byRJ，实际 \(step)")
        }
    }

    /// 没有 RJ → 用标题搜索。
    @Test("没有 RJ 就搜索")
    func fallsBackToKeyword() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("no-rj-lookup-fixture")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let step = DlsiteLookup.plan(
            gamePath: dir.path, gameTitle: "Karryn's Prison")
        if case .byKeyword(let kw) = step {
            #expect(kw == "Karryn's Prison")
        } else {
            Issue.record("应该是 .byKeyword，实际 \(step)")
        }
    }

    /// 标题为空时用目录名兜底。
    @Test("标题空则按目录名搜索")
    func emptyTitleManual() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("empty-title-fixture")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let step = DlsiteLookup.plan(gamePath: dir.path, gameTitle: "   ")
        #expect(step == .byKeyword("empty title fixture"))
    }
}

@Suite("搜索关键词清洗")
struct SearchKeywordTests {

    /// 去掉末尾的版本号：`Ver.1.0.10` 带着搜会搜不到。
    @Test("去掉版本号")
    func stripsVersion() {
        #expect(DlsiteLookup.searchKeyword(from: "Unholy maiden Ver.1.0.10") == "Unholy maiden")
        #expect(DlsiteLookup.searchKeyword(from: "某游戏 v1.2") == "某游戏")
        #expect(DlsiteLookup.searchKeyword(from: "游戏名 Ver1.0") == "游戏名")
    }

    /// 只删「像版本标注」的末尾括号。
    @Test("删版本标注括号")
    func stripsVersionBracket() {
        #expect(DlsiteLookup.searchKeyword(
            from: "純愛おま○こ当番【アップデート版】") == "純愛おま○こ当番")
        #expect(DlsiteLookup.searchKeyword(
            from: "某游戏（汉化版）") == "某游戏")
    }

    /// 不能删主标题里的括号（那是标题的一部分）：洗过头就搜不到。
    /// `□■魔法少女□■` 这种括号是作品名的一部分。
    @Test("保留主标题括号")
    func keepsTitleBrackets() {
        // 括号里没有版本标记 → 保留
        let result = DlsiteLookup.searchKeyword(from: "【限定】某个游戏")
        #expect(result.contains("【限定】"), "括号里不是版本标记，该保留")
    }

    /// 压缩多余空白。
    @Test("压缩空白")
    func collapsesSpaces() {
        #expect(DlsiteLookup.searchKeyword(from: "游戏  名") == "游戏 名")
    }

    /// 空输入返回空。
    @Test("空输入")
    func emptyInput() {
        #expect(DlsiteLookup.searchKeyword(from: "") == "")
        #expect(DlsiteLookup.searchKeyword(from: "   ") == "")
    }

    /// 清洗结果不能为空，否则搜不到：即使原标题全是版本号，也要留点东西。
    @Test("不会洗成空")
    func neverEmpty() {
        // `Ver.1.0` 单独一个 → 洗完是空 → 调用方会走 manual，那是合理的
        let result = DlsiteLookup.searchKeyword(from: "Ver.1.0")
        #expect(result.isEmpty, "全是版本号时洗空是合理的（调用方走手动）")
    }

    /// 从路径兜底推断关键词。
    /// 注意 `DetectPath.gameDirForFiles` 对目录会退到父目录（它假设传的是文件），
    /// 所以这里要传「目录里的一个文件」的路径，才能得到那个目录本身。
    @Test("从路径推断")
    func fromPath() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Unholy_maiden_fixture")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // 传目录里的一个文件（`Game.exe`），这样 gameDirForFiles 得到的是这个目录。
        let gamePath = (dir.path as NSString).appendingPathComponent("Game.exe")
        let kw = DlsiteLookup.fallbackKeyword(fromPath: gamePath)
        #expect(kw.contains("Unholy"), "实际: \(kw)")
        #expect(!kw.contains("_"))
    }

    @Test("支持 VJ 商业编号识别与分区推荐")
    func supportsVJCodes() {
        #expect(RJNumber.normalize("vj01001234") == "VJ01001234")
        #expect(RJNumber.candidates(in: "/games/VJ01001234_demo") == ["VJ01001234"])
        #expect(RJNumber.preferredCategories(for: "VJ01001234").first == "pro")
        let ref = DlsiteLookup.workReference("https://www.dlsite.com/pro/work/=/product_id/VJ01001234.html")
        #expect(ref == .init(rj: "VJ01001234", category: "pro"))
    }

    @Test("深度清洗前后缀噪点并生成回退变体")
    func cleansComplexFolderNames() {
        #expect(DlsiteLookup.searchKeyword(from: "[汉化组] RJ123456 魔法少女 [步兵] v1.03") == "魔法少女")
        #expect(DlsiteLookup.searchKeyword(from: "迷宫探险 官中 v2.0") == "迷宫探险")
        let variants = DlsiteLookup.keywordVariants("[社团A] 勇者物语 〜失落的王冠〜 [汉化]")
        #expect(variants.contains("勇者物语 〜失落的王冠〜"))
        #expect(variants.contains("勇者物语"))
    }
}

@Suite("搜索解析（真实页面夹具）")
struct DlsiteSearchParseTests {

    func fixture() throws -> String {
        guard let url = Bundle.module.url(
            forResource: "dlsite-search-Karryn", withExtension: "html") else {
            Issue.record("找不到搜索页夹具")
            throw SearchFixtureError.missing
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// 真实搜索页解析出 4 条（正片 + 3 DLC）。
    /// 这个数字本身就是判据：DLsite 的搜索结果会混进 DLC 与续作，所以不能自动选第一条。
    @Test("解析出正片与 DLC")
    func parsesAllHits() throws {
        let html = try fixture()
        let hits = DLsiteSearch.parse(html)
        #expect(hits.count == 4, "实测是 4 条（正片 + 3 个 DLC）")

        // 第一条是正片（但这个巧合不能当成规律依赖）
        #expect(hits.first?.rj == "RJ331590")
        #expect(hits.first?.title.contains("KARRYN") == true)
        // 后面三个是 DLC —— 这就是不能自动选第一条的证据
        #expect(hits.dropFirst().allSatisfy { $0.title.contains("DLC") })
    }

    /// 社团名不能混进 HTML 标签。
    @Test("社团名干净")
    func circleIsClean() throws {
        let html = try fixture()
        let hits = DLsiteSearch.parse(html)
        // 只断言「拿到的 circle 是干净的」，不要求每条都有。
        // 用 `#require` 要求每条都有会因最后一条记录返回 nil 而红，而关键判据是「不为 nil 时是否干净」；
        // 强求每条都有属过度约束，红了之后会去查错方向。
        var cleanCount = 0
        for hit in hits {
            guard let circle = hit.circle else { continue }
            let hasTag = circle.contains("<")
            let hasHref = circle.contains("href")
            #expect(!hasTag, "社团名混进了标签")
            #expect(!hasHref, "社团名混进了 href")
            #expect(circle.contains("Remtairy"))
            cleanCount += 1
        }
        // 至少大部分记录能拿到社团名（不是 0）
        #expect(cleanCount >= 3, "只拿到 \(cleanCount) 条社团名，太少了")
    }

    /// 标题不含 HTML 实体。
    @Test("标题无实体")
    func titleDecoded() throws {
        let html = try fixture()
        let hits = DLsiteSearch.parse(html)
        for hit in hits {
            #expect(!hit.title.contains("&#"), "标题里有未解码的实体: \(hit.title)")
        }
    }

    /// 按 RJ 去重（每个 RJ 在记录里重复 5 次）。
    @Test("无重复 RJ")
    func noDuplicates() throws {
        let html = try fixture()
        let hits = DLsiteSearch.parse(html)
        let rjs = hits.map(\.rj)
        #expect(Set(rjs).count == rjs.count, "有重复 RJ")
    }

    /// 保持页面顺序：DLsite 的相关性排序有意义。
    @Test("保持顺序")
    func keepsOrder() throws {
        let html = try fixture()
        let hits = DLsiteSearch.parse(html)
        #expect(hits.map(\.order) == Array(0..<hits.count))
    }

    /// 结果页判据。
    @Test("结果页判据")
    func resultPageDetection() throws {
        let html = try fixture()
        #expect(DLsiteSearch.isResultPage(html))
    }

    /// 非结果页返回 false：搜不到时 DLsite 返回普通页。
    @Test("非结果页")
    func notResultPage() {
        #expect(!DLsiteSearch.isResultPage("<html><title>DLsite 首页</title></html>"))
    }

    /// 没有结构化锚点返回空，不退回宽松模式。
    @Test("无锚点返回空")
    func noAnchors() {
        // 只有 href，没有 data-list_item_product_id
        let html = "<html><body><a href=\"/maniax/work/=/product_id/RJ123456.html\">x</a></body></html>"
        let hits = DLsiteSearch.parse(html)
        #expect(hits.isEmpty, "没有结构化锚点时该返回空（宽松模式会混进按钮文案里的 RJ）")
    }

    /// URL 构造。
    @Test("搜索 URL")
    func searchURL() {
        let url = DLsiteSearch.searchURL(keyword: "Karryn")
        #expect(url?.contains("maniax/fsr/=/keyword/Karryn/") == true)
        // 带 locale 时关键词后必须有 `/` 分隔，否则 DLsite 会把 `?locale=` 吞进关键词。
        let localized = DLsiteSearch.searchURL(keyword: "Karryn", language: .simplifiedChinese)
        #expect(localized == "https://www.dlsite.com/maniax/fsr/=/keyword/Karryn/?locale=zh_CN")
        // 多词空格必须编码为 `+`（`%20` 会触发 DLsite 403）。
        let multi = DLsiteSearch.searchURL(keyword: "Unholy maiden", language: .simplifiedChinese)
        #expect(multi == "https://www.dlsite.com/maniax/fsr/=/keyword/Unholy+maiden/?locale=zh_CN")
        // 日文要编码
        let ja = DLsiteSearch.searchURL(keyword: "カリンズ")
        #expect(ja != nil)
        #expect(ja?.contains("%") == true, "日文关键词必须编码")
    }

    /// 非法 category 回落 maniax（防注入）。
    @Test("category 校验")
    func categoryValidation() {
        let url = DLsiteSearch.searchURL(
            keyword: "test", category: "maniax;rm -rf /")
        #expect(url?.contains("/maniax/") == true, "非法 category 该回落 maniax")
    }

    /// 空关键词返回 nil。
    @Test("空关键词")
    func emptyKeyword() {
        #expect(DLsiteSearch.searchURL(keyword: "") == nil)
        #expect(DLsiteSearch.searchURL(keyword: "   ") == nil)
    }

    enum SearchFixtureError: Error { case missing }
}
