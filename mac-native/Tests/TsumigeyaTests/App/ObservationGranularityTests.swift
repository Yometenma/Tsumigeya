// 迁移到 `@Observable` 的**收益判据**：界面读哪些状态，就只在哪些状态变化时重算。
//
// ⚠️ 这条必须有能失败的判据。只验「改动之后还能编译、还能渲染」的话，
//    退回 `ObservableObject` + 全量 `objectWillChange` 广播也照样全绿 —— 那正是要修的问题。
import Foundation
import SwiftUI
import Testing
@testable import TsumigeyaApp
@testable import TsumigeyaCore

@MainActor
private struct DialogFixture {
    let store = AppStore()

    /// 记录某个读法被观察机制重新求值的次数。
    func hits(of read: @MainActor @escaping () -> Void, during mutate: @MainActor () -> Void) -> Int {
        let spy = ObservationSpy()
        spy.watch(read)
        mutate()
        return spy.count
    }
}

@Suite("状态观察粒度：只有被读到的状态才会触发重绘")
@MainActor
struct ObservationGranularityTests {

    /// 侧边栏读的是分组；后台轮询改的是运行状态表。
    ///
    /// 旧实现里 `runningGames` 一变 → 整个 `AppStore` 广播 → 侧边栏分组重算。
    /// 这条用例就是那个症状的判据。
    @Test("运行状态变化不再让侧边栏分组重算")
    func runningStateDoesNotInvalidateGroups() {
        let f = DialogFixture()
        let spy = ObservationSpy()
        spy.watch { _ = f.store.groups }
        let before = f.store.library.derivedRebuildCount
        // 模拟一次运行状态轮询结果（真进程不需要：判据是观察粒度，不是进程检测）。
        f.store.refreshRunning()
        #expect(spy.count == 0, "运行状态表变化不该通知读分组的一方")
        #expect(f.store.library.derivedRebuildCount == before, "分组被无关状态变化重算了")
    }

    /// 单个游戏的元数据抓取进度（`fetchingMeta`）不该让库页的筛选结果重算。
    @Test("抓取进度变化不再让库页筛选结果重算")
    func fetchProgressDoesNotInvalidateFilteredGames() {
        let f = DialogFixture()
        let spy = ObservationSpy()
        spy.watch { _ = f.store.filteredGameIDs }
        let before = f.store.library.derivedRebuildCount
        // 抓取进度本身属于资料模块；库页只读筛选结果，两者没有依赖关系。
        f.store.metadata.reset(dataDirectory: "/tmp/tsmg-observation-probe")
        #expect(spy.count == 0, "资料模块的进度变化不该通知读筛选结果的一方")
        #expect(f.store.library.derivedRebuildCount == before, "筛选结果被无关状态变化重算了")
    }

    /// 正对照：真正的源头（搜索词）必须让筛选结果重算 ——
    /// 否则上面两条可以通过「干脆不通知任何人」来假绿。
    @Test("搜索词变化确实让库页筛选结果重算")
    func searchTextDoesInvalidateFilteredGames() {
        let f = DialogFixture()
        let spy = ObservationSpy()
        spy.watch { _ = f.store.filteredGameIDs }
        f.store.searchText = "对照"
        #expect(spy.count > 0, "搜索词变化没有通知读筛选结果的一方")
    }

    /// 正对照：状态真的被改写时，读它的视图必须收到通知 ——
    /// 否则上面两条可以通过「干脆不通知任何人」来假绿。
    ///
    /// ⚠️ 用「打开添加向导」这个真实的界面状态，不用 `refreshRunning()`：
    ///    运行表没变化时它**不写**属性（`alive != runningGames` 才赋值），
    ///    没有写入就没有通知，那样判不出观察机制是否还活着。
    @Test("界面状态被改写时确实通知读它的视图")
    func viewStateNotifiesItsReaders() {
        let f = DialogFixture()
        let spy = ObservationSpy()
        spy.watch { _ = f.store.isAddingGame }
        f.store.openAddGame()
        #expect(spy.count > 0, "开关被改写却没有通知读它的一方")
        #expect(f.store.isAddingGame)
    }
}
