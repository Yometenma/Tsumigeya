// 库页的筛选判据（纯函数，唯一来源）。
//
// 抽成纯函数是为了能被单测覆盖：筛选写错时界面只是少显示几个游戏，不报错也不崩，
// 靠肉眼发现不了。
import Foundation

public enum LibraryFilter {

    /// 应用筛选。
    ///
    /// - Parameters:
    ///   - games: 全部游戏（已按 id 排序）
    ///   - searchText: 搜索关键词（匹配标题 / 路径，大小写不敏感）
    ///   - onlyUnbound: 只看未绑定引擎的游戏
    ///   - hasBinding: 判断一个游戏是否「已绑定」（由调用方给判据，见下）
    ///
    /// - Returns: 过滤后的列表（保持传入顺序）
    public static func apply(
        games: [GameRecord],
        searchText: String,
        onlyUnbound: Bool,
        hasBinding: (GameRecord) -> Bool,
        metadata: (GameRecord) -> DlsiteWork? = { _ in nil }
    ) -> [GameRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = query.lowercased()

        return games.filter { game in
            // 「只看未绑定」优先
            if onlyUnbound && hasBinding(game) { return false }
            // 空搜索 = 不过滤
            if lower.isEmpty { return true }
            // 标题或路径命中
            //
            // 用 `localizedCaseInsensitiveContains` 而不是 `contains`：大小写与全半角都要容忍。
            if game.gameTitle.localizedCaseInsensitiveContains(lower) { return true }
            if game.gamePath.localizedCaseInsensitiveContains(lower) { return true }
            // 引擎名也参与搜索（用户可能想找「mkxpz 的游戏」）
            if game.gameEngine.localizedCaseInsensitiveContains(lower) { return true }
            if let work = metadata(game) {
                let text = [work.title, work.circle, work.series, work.releaseDate, work.rj].compactMap { $0 }
                    + work.tags + work.languages + work.creators + work.voiceActors
                if text.contains(where: { $0.localizedCaseInsensitiveContains(lower) }) { return true }
            }
            return false
        }
    }
}
