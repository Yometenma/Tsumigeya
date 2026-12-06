import Foundation

public enum LibraryFilter {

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
