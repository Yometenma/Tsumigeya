// 冷启动读盘与 `AppStore.load()` 的并发判据。
//
// 这一组守的是两件事，不是「还能不能编译」：
//  ① 读盘真的离开了主线程（重活期间主线程能继续跑别的任务）
//  ② 两轮 `load()` 交叉完成时，**先发起的那轮不能回写**后一轮的状态
import Foundation
import Testing
@testable import TsumigeyaCore
@testable import TsumigeyaApp

@Suite("冷启动加载的并发与令牌", .serialized)
@MainActor
struct AppStoreLoadConcurrencyTests {

    private func directory(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("load-concurrency-\(name)-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writeGames(_ games: [GameRecord], to dir: URL) throws {
        let map = GameMap(games: Dictionary(uniqueKeysWithValues: games.map { ($0.id, $0) }))
        try #require(JSONStore.save(map, to: dir.appendingPathComponent("games.json")) == nil)
    }

    private func game(_ id: String, _ title: String) -> GameRecord {
        GameRecord(id: id, gameTitle: title, gamePath: "/games/\(id)/Game.exe", gameEngine: "nwjs")
    }

    private func stop(_ store: AppStore) {
        store.metadata.cancelAll(); store.cancelBatchMeta(); store.stopRunningPoll()
    }

    @Test("两轮加载交叉完成：先发起的那轮不回写后一轮的状态")
    func staleLoadDoesNotOverwrite() async throws {
        let oldDir = try directory("old"); defer { try? FileManager.default.removeItem(at: oldDir) }
        let newDir = try directory("new"); defer { try? FileManager.default.removeItem(at: newDir) }
        try writeGames([game("1", "旧库游戏")], to: oldDir)
        try writeGames([game("2", "新库游戏")], to: newDir)

        let store = AppStore()
        store.ownsInterfaceLanguage = false
        defer { stop(store) }

        // 第一轮（oldDir）**先把旧目录读完**再卡住，然后才返回 —— 这正是
        // 「读盘慢的那一轮晚回来」的形态：它手里拿的是过期的旧快照。
        let gate = Gate()
        let oldPath = oldDir.path
        store.loadSnapshot = { path in
            let snapshot = LibrarySnapshotLoader.load(dataDir: path)
            if path == oldPath {
                await gate.enter()
                await gate.wait()
            }
            return snapshot
        }

        let first = Task { await store.load(dataDirectory: oldDir.path) }
        try await waitUntil { await gate.isEntered }
        #expect(store.isLoading)

        await store.load(dataDirectory: newDir.path)
        #expect(store.dataDir == newDir.path)
        #expect(store.games.map(\.id) == ["2"])
        #expect(store.games.first?.gameTitle == "新库游戏")
        #expect(store.isLoading == false)

        // 放行旧一轮：它手里的快照是 oldDir 的内容，绝不能盖掉上面那个结果。
        await gate.open()
        await first.value

        #expect(store.dataDir == newDir.path, "旧一轮不能把数据目录改回 oldDir")
        #expect(store.games.map(\.id) == ["2"], "旧一轮的快照不能回写")
        #expect(store.isLoading == false)
    }

    /// 读盘不占主 actor：判据是**顺序**，不是拍数或耗时。
    ///
    /// ⚠️ 这条不注入读盘实现 —— 注入的闭包会自己决定在哪个执行器上跑，
    ///    测出来的就不是生产路径（变异验证时踩到过：注入版本把读盘放回主 actor 也照样绿）。
    ///
    /// 做法：`load()` 进行中，从后台线程往主 actor 排一个 ping，
    /// 记录它落地时 `load` **是否已经结束**：
    ///   · 读盘在主线程上同步跑 → 主 actor 整段被占，ping 只能等 `load` 返回后才落地；
    ///   · 读盘在后台 → ping 在 `load` 还没结束时就落地。
    ///
    /// 为什么不用「拍数」或「最长停顿」：那是纯计时判据，与并行跑的其他套件抢主 actor 时
    /// 会误报（实测出现过「窗口内一拍都没落地」的假失败）。顺序判据不受调度抖动影响。
    /// 单次尝试仍可能因为别处占着主 actor 而测不到，所以最多重试 3 次，
    /// 只要有一次测到「load 未结束时主 actor 仍在服务」就成立。
    @Test("读盘期间主 actor 仍在服务：冷启动不压住首帧")
    func readKeepsMainActorResponsive() async throws {
        let dir = try directory("responsive"); defer { try? FileManager.default.removeItem(at: dir) }
        // 20000 条足够让「同步读盘」占住主 actor 远超 ping 的排队时间。
        let games = (1...20000).map { game("\($0)", "游戏\($0)") }
        try writeGames(games, to: dir)

        let store = AppStore()
        store.ownsInterfaceLanguage = false
        defer { stop(store) }

        var servedDuringLoad = false
        for _ in 0..<3 where !servedDuringLoad {
            let state = LoadState()
            let pinger = Task.detached {
                // 给 `load()` 一点时间进到读盘，再排 ping。
                try? await Task.sleep(for: .milliseconds(3))
                await MainActor.run { state.notePingWhileLoading() }
            }
            await store.load(dataDirectory: dir.path)
            state.markFinished()
            await pinger.value
            servedDuringLoad = state.pingLandedBeforeFinish
        }

        #expect(store.games.count == 20000)
        #expect(servedDuringLoad, "load() 期间主 actor 一直没被调度：读盘仍占着主线程")
    }

    @Test("同目录连续两轮：旧一轮不回写较新的内容")
    func sameDirectoryReloadKeepsLatest() async throws {
        let dir = try directory("same"); defer { try? FileManager.default.removeItem(at: dir) }
        try writeGames([game("1", "第一版")], to: dir)

        let store = AppStore()
        store.ownsInterfaceLanguage = false
        defer { stop(store) }

        // 第一轮读到「第一版」后卡住；期间库被改成「第二版」，第二轮读完并落地。
        // 放行后第一轮拿的是过期的「第一版」—— 同名目录时只看 dataDir 是分不出的。
        let gate = Gate()
        let target = dir.path
        store.loadSnapshot = { path in
            let snapshot = LibrarySnapshotLoader.load(dataDir: path)
            if path == target, snapshot.games.first?.gameTitle == "第一版" {
                await gate.enter()
                await gate.wait()
            }
            return snapshot
        }
        let first = Task { await store.load(dataDirectory: dir.path) }
        try await waitUntil { await gate.isEntered }

        store.loadSnapshot = { path in
            await LibrarySnapshotLoader.loadInBackground(dataDir: path)
        }
        try writeGames([game("1", "第二版")], to: dir)
        await store.load(dataDirectory: dir.path)
        #expect(store.games.first?.gameTitle == "第二版")

        await gate.open()
        await first.value
        #expect(store.games.first?.gameTitle == "第二版", "旧一轮不能回写同名目录的更旧内容")
        #expect(store.dataDir == dir.path)
    }

    /// 轮询到条件成立（测试里没有可等待的通知）。
    private func waitUntil(_ condition: () async -> Bool) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(4))
        var satisfied = await condition()
        while !satisfied, ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(10))
            satisfied = await condition()
        }
        try #require(satisfied, "条件未在期限内成立")
    }
}

/// 用来把某一轮加载卡在读盘里，稳定复现「后发起的先完成」。
private actor Gate {
    private var entered = false
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var isEntered: Bool { entered }

    func enter() { entered = true }

    func wait() async {
        if opened { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        opened = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}

/// 记录「ping 落地时 load 结束了没有」。
@MainActor
private final class LoadState {
    private var finished = false
    private(set) var pingLandedBeforeFinish = false

    func markFinished() { finished = true }

    func notePingWhileLoading() {
        if !finished { pingLandedBeforeFinish = true }
    }
}
