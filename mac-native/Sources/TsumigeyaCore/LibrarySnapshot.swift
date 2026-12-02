// 游戏库冷启动读盘：一次把 `games.json`、`library-meta.json` 与全部旁挂元数据
// 读成一份不可变快照，供界面层在后台执行后回主线程一次性赋值。
//
// 不抽出来的话，解码、排序与分类 reconcile 的扫盘写盘全部落在冷启动首帧上，界面在
// 读完之前一帧都画不出来。
//
// 这里只做读盘与结构重建，不持有界面状态，所以可以整体放到后台线程。写回仍走
// `GameLibraryState` / `LibraryClassification` 的既有入口：那些必须各自重新严格读盘，
// 不能拿这份快照回写。
import Foundation

/// 一次冷启动读盘的结果。
///
/// 全部字段都是不可变值：后台读完交给主线程赋值，中间不会被别的写入改动。
public struct LibrarySnapshot: Sendable {
    /// 库里的游戏（按 id 数值排序，即库页显示顺序）。
    public var games: [GameRecord]
    /// 读 `games.json` 失败的原因（`nil` = 读成功）。
    public var loadError: String?
    public var categories: CategoryDefs
    public var assignments: CategoryAssignments
    /// `library-meta.json` 里各游戏的人工分类覆盖（原始 `classification` 对象）。
    public var classificationOverrides: [String: JSONValue]
    /// 旁挂的 DLsite 元数据（搜索过滤按作品信息匹配时用）。
    public var searchMetadata: [String: GameDlsiteMeta]
    /// 游玩统计（`play-stats.json`），随快照一并在后台读取。
    public var playStats: [String: PlayStatsRecord]
    /// 已有资料的自动分类（`LibraryClassification.reconcile`）失败的原因。
    ///
    /// 只带错误原文，文案由界面层拼（那份 key 在 App 的 `.lproj` 里，Core 拼不出正确译文）。
    public var reconcileError: String?

    public init(
        games: [GameRecord] = [],
        loadError: String? = nil,
        categories: CategoryDefs = [:],
        assignments: CategoryAssignments = [:],
        classificationOverrides: [String: JSONValue] = [:],
        searchMetadata: [String: GameDlsiteMeta] = [:],
        playStats: [String: PlayStatsRecord] = [:],
        reconcileError: String? = nil
    ) {
        self.games = games
        self.loadError = loadError
        self.categories = categories
        self.assignments = assignments
        self.classificationOverrides = classificationOverrides
        self.searchMetadata = searchMetadata
        self.playStats = playStats
        self.reconcileError = reconcileError
    }
}

public enum LibrarySnapshotLoader {

    /// 读一份完整快照（同步、会读盘，不要在 `@MainActor` 上直接调）。
    ///
    /// 顺序不能变：先读 `games.json` → 再 reconcile（按现有游戏重建自动分类，需要游戏 id
    /// 列表）→ 最后读 `library-meta.json`，这样分类归属带的是本轮 reconcile 的结果。
    public static func load(dataDir: String) -> LibrarySnapshot {
        let file = GameLibraryFile(dataDir: dataDir)
        var games: [GameRecord] = []
        var loadError: String?
        do {
            games = try file.read().ordered
        } catch {
            loadError = "\(error)"
        }

        var reconcileError: String?
        if loadError == nil {
            do {
                _ = try LibraryClassification.change(
                    .reconcile(gameIDs: games.map(\.id)), dataDir: dataDir)
            } catch {
                // 失败只是「自动分类没跟上」，不影响读库本身。
                reconcileError = "\(error)"
            }
        }

        let loaded = LibraryMetaStore.load(dataDir: dataDir)
        let overrides = Dictionary(uniqueKeysWithValues: games.compactMap { game -> (String, JSONValue)? in
            guard let state = loaded.raw[game.id]?.objectValue?["classification"] else { return nil }
            return (game.id, state)
        })

        return LibrarySnapshot(
            games: games,
            loadError: loadError,
            categories: loaded.meta.categories,
            assignments: loaded.meta.assignments,
            classificationOverrides: overrides,
            searchMetadata: GameMetaStore.loadAll(dataDir: dataDir),
            playStats: PlayStatsStore.load(dataDir: dataDir),
            reconcileError: reconcileError)
    }

    /// 后台读一份快照（`Task.detached`，不占调用方所在的执行器）。
    public static func loadInBackground(dataDir: String) async -> LibrarySnapshot {
        await Task.detached(priority: .userInitiated) { load(dataDir: dataDir) }.value
    }
}
