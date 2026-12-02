import Foundation
import Testing
@testable import TsumigeyaCore
@testable import TsumigeyaApp

@Suite("游戏库索引与派生缓存", .serialized)
@MainActor
struct LibraryDerivedCacheTests {
    private func root() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("library-cache-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeStore(_ dir: URL, ids: [String] = ["1", "2", "3"]) async throws -> AppStore {
        var games: [String: GameRecord] = [:]
        for id in ids {
            games[id] = GameRecord(id: id, gameTitle: "游戏" + id, gamePath: "/games/\(id)/Game.exe", gameEngine: "nwjs")
        }
        try #require(JSONStore.save(GameMap(games: games), to: dir.appendingPathComponent("games.json")) == nil)
        // ⚠️ 临时 store 不接管全局界面语言：`load` 会把「空设置」算成跟随系统并写进
        //    `InterfaceLanguageStore.shared`，让并行跑的界面语言套件按别的语言取表。
        let store = AppStore()
        store.ownsInterfaceLanguage = false
        await store.load(dataDirectory: dir.path)
        return store
    }

    private func stop(_ store: AppStore) {
        store.metadata.cancelAll(); store.cancelBatchMeta(); store.stopRunningPoll()
    }

    /// 单条查询走索引：`games` 换掉之后立刻能查到新记录。
    @Test("按 id 查游戏跟随 games 更新")
    func indexFollowsGames() async throws {
        let dir = try root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try await makeStore(dir); defer { stop(store) }
        #expect(store.game(id: "2")?.gameTitle == "游戏2")
        #expect(store.library.game(id: "999") == nil)
        #expect(store.updateGame(id: "2", title: "改名", engine: "nwjs", gameArgs: [:]))
        #expect(store.library.game(id: "2")?.gameTitle == "改名")
        store.deleteGame(id: "3")
        #expect(store.library.game(id: "3") == nil)
    }

    /// ⚠️ 这条是本改动的核心判据：**重绘多次不再重算**。
    ///    去掉缓存（每次都重算）时这里会立刻变红。
    @Test("重复读取不重算派生结果")
    func repeatedReadsAreCached() async throws {
        let dir = try root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try await makeStore(dir); defer { stop(store) }
        _ = store.filteredGames
        _ = store.groups
        let baseline = store.library.derivedRebuildCount
        for _ in 0..<50 {
            _ = store.filteredGames
            _ = store.groups
        }
        #expect(store.library.derivedRebuildCount == baseline, "重复读取又重新算了一遍派生结果")
    }

    /// 源头一变就必须重算，否则界面会显示过期列表。
    @Test("搜索、分类与记录变化都会让缓存失效")
    func invalidation() async throws {
        let dir = try root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try await makeStore(dir); defer { stop(store) }
        #expect(store.groups.count == 1)
        #expect(store.groups.first?.id == "__unassigned")

        store.searchText = "游戏2"
        #expect(store.filteredGames.map(\.id) == ["2"])
        var count = store.library.derivedRebuildCount
        store.searchText = "游戏2"
        #expect(store.library.derivedRebuildCount == count, "搜索词没变却重算了")

        store.searchText = ""
        #expect(store.filteredGames.count == 3)

        #expect(store.createCategory(name: "收藏"))
        let id = try #require(store.categories.first { $0.value.name == "收藏" }?.key)
        store.setCategoryMembership(gameId: "1", categoryId: id, member: true)
        #expect(store.groups.first?.id == id)
        #expect(store.groups.last?.id == "__unassigned")

        count = store.library.derivedRebuildCount
        store.activeCategory = id
        #expect(store.filteredGames.map(\.id) == ["1"])
        #expect(store.library.derivedRebuildCount > count, "改了筛选分类却没重算")
    }

    /// 侧边栏 `onChange(of:)` 读的是缓存的 id 列表：重复读不能重算派生结果。
    ///
    /// ⚠️ 反面判据是旧写法 `filteredGames.map(\.id)` —— 它每次重绘都新建一个
    ///    `[String]` 再比较；这里要求「重复读不再重建数组」。
    @Test("筛选结果的 id 列表也走缓存")
    func filteredGameIDsAreCached() async throws {
        let dir = try root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try await makeStore(dir); defer { stop(store) }
        #expect(store.filteredGameIDs == ["1", "2", "3"])
        let baseline = store.library.derivedRebuildCount
        for _ in 0..<50 { _ = store.filteredGameIDs }
        #expect(store.library.derivedRebuildCount == baseline, "重复读 id 列表又重算了派生结果")

        // 源头一变，id 列表必须跟着变（不能返回上一轮的缓存）。
        store.searchText = "游戏2"
        #expect(store.filteredGameIDs == ["2"])
        store.searchText = ""
        #expect(store.filteredGameIDs == ["1", "2", "3"])
    }

    /// 三条分组语义原样保留：多归属、未归类放最后、空组隐藏。
    @Test("分组语义不变：多归属、未归类在最后、空组不显示")
    func groupSemantics() async throws {
        let dir = try root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try await makeStore(dir); defer { stop(store) }
        #expect(store.createCategory(name: "甲"))
        #expect(store.createCategory(name: "乙"))
        let first = try #require(store.categories.first { $0.value.name == "甲" }?.key)
        let second = try #require(store.categories.first { $0.value.name == "乙" }?.key)

        // 多归属：游戏 1 同时进两个分组
        store.setCategoryMembership(gameId: "1", categoryId: first, member: true)
        store.setCategoryMembership(gameId: "1", categoryId: second, member: true)
        let groups = store.groups
        #expect(groups.count == 3)
        #expect(groups[0].games.map(\.id) == ["1"])
        #expect(groups[1].games.map(\.id) == ["1"])
        // 未归类仍在最后，且只剩没归属的 2 / 3
        #expect(groups[2].id == "__unassigned")
        #expect(groups[2].games.map(\.id) == ["2", "3"])

        // 空组隐藏：把「乙」里唯一的游戏摘掉，该组整个不出现
        store.setCategoryMembership(gameId: "1", categoryId: second, member: false)
        #expect(!store.groups.contains { $0.id == second })
    }

    /// 搜索把归类游戏全滤掉时，未归类不能把它们算进去（判据是「没有归属记录」）。
    @Test("搜索过滤不影响未归类的判据")
    func unassignedUsesAssignments() async throws {
        let dir = try root(); defer { try? FileManager.default.removeItem(at: dir) }
        let store = try await makeStore(dir); defer { stop(store) }
        #expect(store.createCategory(name: "收藏"))
        let id = try #require(store.categories.first { $0.value.name == "收藏" }?.key)
        store.setCategoryMembership(gameId: "1", categoryId: id, member: true)

        store.searchText = "游戏1"
        let groups = store.groups
        #expect(groups.map(\.id) == [id], "只剩被归类的那一条时不该冒出未分类")
        #expect(groups.first?.games.map(\.id) == ["1"])
    }
}
