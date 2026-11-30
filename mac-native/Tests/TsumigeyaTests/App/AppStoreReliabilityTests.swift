import Foundation
import AppKit
import Testing
@testable import TsumigeyaApp
@testable import TsumigeyaCore

@Suite("应用状态与持久化", .serialized)
@MainActor
struct AppStoreReliabilityTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// ⚠️ **「自动识别未装引擎的游戏」必须真的影响批量扫描**。
    ///
    /// 守的是：这个开关曾经完全没有消费者，界面能改、结果不变。
    /// 现在关掉时 `scanGames` 会滤掉引擎未就绪的候选，并把跳过数量报给界面。
    ///
    /// 夹具：一个 `kirikiri` 目录（数据目录里没有它的运行时）+
    /// 一个 `wine` 目录（Wine 由系统运行时兜底判定，这里只关心 kirikiri 被滤掉）。
    @Test("关掉未装引擎识别时批量扫描跳过这些候选并计数")
    func scanSkipsUninstalledWhenDisabled() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }

        // 造两个可识别的游戏目录
        let root = dir.appendingPathComponent("games")
        for name in ["A", "B"] {
            let game = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: game, withIntermediateDirectories: true)
            try Data().write(to: game.appendingPathComponent("data.xp3"))
        }

        let store = AppStore()
        let dataRoot = dir.appendingPathComponent("data")
        // 数据目录必须真的存在：`setSetting` 会立刻写 global-settings.json。
        try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true)
        await store.load(dataDirectory: dataRoot.path)
        // 数据目录里没有安装任何运行时 → kirikiri 视为「未装」
        store.refreshInstalledEngines()
        try #require(!store.isEngineInstalled("kirikiri"))

        // ① 开着（默认）：两个都应入选，且跳过数为 0
        let kept = try await store.scanGames(folder: root.path)
        #expect(kept.candidates.count == 2)
        #expect(kept.skippedUninstalled == 0)

        // ② 关掉：全部跳过，数量对得上
        store.setSetting(.nonInstalledAutodetect, .bool(false))
        #expect(store.operationError == nil, "设置写入失败：\(String(describing: store.operationError))")
        let skipped = try await store.scanGames(folder: root.path)
        #expect(skipped.candidates.isEmpty)
        #expect(skipped.skippedUninstalled == 2)
    }

    @Test("快照检查拒绝纯色和单点噪声，能识别中央稀疏内容")
    func blankSnapshotControls() throws {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 400,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let white = NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 1)
        let black = NSColor(deviceRed: 0, green: 0, blue: 0, alpha: 1)
        for y in 0..<400 {
            for x in 0..<640 { bitmap.setColor(white, atX: x, y: y) }
        }
        #expect(UISnapshot.checkBlank(bitmap))
        bitmap.setColor(black, atX: 320, y: 198)
        #expect(UISnapshot.checkBlank(bitmap))
        for y in 196..<212 {
            for x in 280..<360 { bitmap.setColor(black, atX: x, y: y) }
        }
        #expect(!UISnapshot.checkBlank(bitmap))
    }

    @Test("损坏游戏库不能被添加操作覆盖，重试仍报告错误")
    func corruptLibraryIsNotAnEmptyLibrary() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("games.json")
        let original = Data("{broken".utf8)
        try original.write(to: url)
        let store = AppStore()
        await store.load(dataDirectory: dir.path)
        #expect(store.loadError != nil)
        #expect(!store.addGame(title: "新游戏", folder: dir.path, engine: "nwjs"))
        #expect(try Data(contentsOf: url) == original)
        await store.load(dataDirectory: dir.path)
        #expect(store.loadError != nil)
    }

    @Test("移除游戏同时清理关联记录，复用编号不串元数据")
    func deleteClearsAssociatedData() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AppStore()
        await store.load(dataDirectory: dir.path)
        #expect(store.addGame(title: "旧游戏", folder: dir.path, engine: "nwjs"))
        let game = try #require(store.games.first)
        let meta = GameDlsiteMeta(work: DlsiteWork(rj: "RJ123456", title: "旧作品", fetchedAt: "2026-11-16"))
        #expect(store.updateMeta(gameId: game.id, meta: meta))
        #expect(store.createCategory(name: "收藏"))
        let category = try #require(store.categories.keys.first)
        store.setCategoryMembership(gameId: game.id, categoryId: category, member: true)
        let stats = dir.appendingPathComponent("play-stats.json")
        #expect(JSONStore.save([game.id: JSONValue.object(["seconds": .int(30)]), "future": .bool(true)], to: stats) == nil)
        store.deleteGame(id: game.id)
        #expect(store.games.isEmpty)
        #expect(store.meta(for: game.id) == nil)
        #expect(store.assignments[game.id] == nil)
        #expect(store.categories[category] != nil)
        let savedStats = try #require(JSONStore.load([String: JSONValue].self, from: stats).value)
        #expect(savedStats[game.id] == nil)
        #expect(savedStats["future"] == .bool(true))
        #expect(store.addGame(title: "新游戏", folder: dir.path, engine: "nwjs"))
        #expect(store.games.first?.id == game.id)
        #expect(store.meta(for: game.id) == nil)
    }

    @Test("手动存档目录写回并保留未知字段，清除后恢复自动探测")
    func saveDirectoryOverridePersists() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let saves = dir.appendingPathComponent("手动存档")
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)

        let store = AppStore()
        await store.load(dataDirectory: dir.path)
        #expect(store.addGame(title: "测试游戏", folder: dir.path, engine: "tyrano"))
        let game = try #require(store.games.first)

        let gamesURL = dir.appendingPathComponent("games.json")
        guard case .loaded(var map) = JSONStore.load(GameMap.self, from: gamesURL, quarantineCorrupt: false) else {
            Issue.record("games.json 应该可读")
            return
        }
        map.games[game.id]?.unknownFields["futureField"] = .object(["kept": .bool(true)])
        #expect(JSONStore.save(map, to: gamesURL) == nil)
        await store.load(dataDirectory: dir.path)

        #expect(store.setSaveDirectoryOverride(gameId: game.id, path: saves.path))
        #expect(store.games.first?.saveDirectoryOverride == saves.standardizedFileURL.path)
        let saved = try #require(JSONStore.load(GameMap.self, from: gamesURL).value?.games[game.id])
        #expect(saved.saveDirectoryOverride == saves.standardizedFileURL.path)
        #expect(saved.unknownFields["futureField"] == .object(["kept": .bool(true)]))

        #expect(store.setSaveDirectoryOverride(gameId: game.id, path: nil))
        #expect(store.games.first?.saveDirectoryOverride == nil)
        let cleared = try #require(JSONStore.load(GameMap.self, from: gamesURL).value?.games[game.id])
        #expect(cleared.unknownFields["tsumigeyaSaveDirectory"] == nil)
        #expect(cleared.unknownFields["futureField"] == .object(["kept": .bool(true)]))
    }
    @Test("元数据写失败不更新缓存，并给出可呈现错误")
    func failedMetaWriteDoesNotPublishSuccess() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AppStore()
        await store.load(dataDirectory: dir.path)
        let url = dir.appendingPathComponent("library-meta.json")
        let original = Data("{broken".utf8)
        try original.write(to: url)
        let meta = GameDlsiteMeta(work: DlsiteWork(rj: "RJ123456", fetchedAt: "2026-11-16"))
        #expect(!store.updateMeta(gameId: "1", meta: meta))
        #expect(store.gameMeta["1"] == nil)
        #expect(store.lastAddGameError != nil)
        #expect(try Data(contentsOf: url) == original)
    }

    @Test("启动直接应用持久化的删除确认设置，写入失败不发布临时值")
    func settingsLoadAndFailure() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("global-settings.json")
        #expect(JSONStore.save(["deletionConfirmation": JSONValue.bool(false)], to: url) == nil)
        let store = AppStore()
        await store.load(dataDirectory: dir.path)
        #expect(!store.settingBool(.deletionConfirmation))
        try FileManager.default.createDirectory(at: Backup.path(for: url), withIntermediateDirectories: true)
        store.setSetting(.deletionConfirmation, .bool(true))
        #expect(!store.settingBool(.deletionConfirmation))
        #expect(store.operationError != nil)
        #expect(JSONStore.load([String: JSONValue].self, from: url).value?["deletionConfirmation"] == .bool(false))
    }

    @Test("残留安装目录可重试，取消后等待原任务释放槽位")
    func incompleteEngineCanRetry() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = URL(fileURLWithPath: BinaryPaths.moduleDir(dir.path, "nwjs"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = AppStore()
        await store.load(dataDirectory: dir.path)
        store.installEngine("nwjs", force: false)
        let token = try #require(store.installTokens["nwjs"])
        let task = try #require(store.installTasks["nwjs"])
        #expect(store.engineErrors["nwjs"] == nil)
        store.cancelEngineInstall("nwjs")
        #expect(store.installTasks["nwjs"] != nil)
        store.installEngine("nwjs", force: false)
        #expect(store.installTokens["nwjs"] == token)
        await task.value
        #expect(store.installTasks["nwjs"] == nil)
        #expect(store.engineProgress["nwjs"] == nil)
        #expect(store.engineErrors["nwjs"] == nil)
    }
}
