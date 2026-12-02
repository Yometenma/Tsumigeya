// 游玩统计、按引擎粒度的卸载锁定、批量连续核对队列、接口连通测试与翻译未应用改动追踪的行为判据。
import Foundation
import Testing
@testable import TsumigeyaApp
@testable import TsumigeyaCore

@Suite("游玩时长统计与保真")
struct PlayStatsTests {

    @Test("记录游玩会话累加时长与次数，并保留顶层与单条未知字段")
    func recordSessionAccumulatesAndPreservesUnknownFields() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("play-stats-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let seed: [String: JSONValue] = [
            "schemaVersion": .int(1),
            "1": .object([
                "totalSeconds": .int(120),
                "sessions": .int(2),
                "customNote": .string("keep-me"),
            ]),
        ]
        try #require(JSONStore.save(seed, to: PlayStatsStore.fileURL(dataDir: dir.path)) == nil)

        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let end = start.addingTimeInterval(300)
        let result = PlayStatsStore.recordSession(dataDir: dir.path, gameID: "1", startedAt: start, endedAt: end)
        let updated = try result.get()
        #expect(updated.totalSeconds == 420)
        #expect(updated.sessions == 3)
        #expect(updated.lastPlayedAt != nil)

        let raw = try #require(
            JSONStore.load([String: JSONValue].self, from: PlayStatsStore.fileURL(dataDir: dir.path), quarantineCorrupt: false).value
        )
        #expect(raw["schemaVersion"] == .int(1))
        #expect(raw["1"]?.objectValue?["customNote"] == .string("keep-me"))
    }

    @Test("损坏的 play-stats.json 不会被覆盖")
    func corruptPlayStatsNeverOverwritten() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("play-stats-corrupt-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = PlayStatsStore.fileURL(dataDir: dir.path)
        let corrupt = Data("{broken json".utf8)
        try corrupt.write(to: url)

        let result = PlayStatsStore.recordSession(
            dataDir: dir.path, gameID: "1",
            startedAt: Date().addingTimeInterval(-60), endedAt: Date())
        if case .success = result {
            Issue.record("损坏的 play-stats.json 不应成功写入")
        }
        #expect(try Data(contentsOf: url) == corrupt)
    }

    @Test("时长格式化覆盖不足一分钟、分钟、整小时与小时加分钟")
    func durationFormattingCoversAllBuckets() {
        #expect(PlayStatsStore.formatDuration(seconds: 25) == "不足 1 分钟")
        #expect(PlayStatsStore.formatDuration(seconds: 600) == "10 分钟")
        #expect(PlayStatsStore.formatDuration(seconds: 7200) == "2 小时")
        #expect(PlayStatsStore.formatDuration(seconds: 5400) == "1 小时 30 分钟")
    }
}

@Suite("引擎锁定范围、连续核对队列与游玩记录回写")
@MainActor
struct WorkflowStoreTests {

    private func makeStoreWithGames(_ games: [GameRecord]) async throws -> (URL, AppStore) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("workflow-store-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let map = GameMap(games: Dictionary(uniqueKeysWithValues: games.map { ($0.id, $0) }))
        try #require(JSONStore.save(map, to: dir.appendingPathComponent("games.json")) == nil)
        let store = AppStore()
        store.ownsInterfaceLanguage = false
        await store.load(dataDirectory: dir.path)
        return (dir, store)
    }

    @Test("卸载与安装锁只限制正在被运行中游戏占用的运行时（含 Tyrano 复用 NW.js）")
    func runtimeLockIsScopedToRunningEngine() async throws {
        let games = [
            GameRecord(id: "1", gameTitle: "RPG", gamePath: "/tmp/g1/Game.exe", gameEngine: "mkxpz"),
            GameRecord(id: "2", gameTitle: "Tyrano", gamePath: "/tmp/g2/index.html", gameEngine: "tyrano"),
        ]
        let (dir, store) = try await makeStoreWithGames(games)
        defer { try? FileManager.default.removeItem(at: dir) }

        store.runningGames = ["1": 99999]
        #expect(store.isRuntimeInUse("mkxpz"))
        #expect(!store.isRuntimeInUse("nwjs"))
        #expect(!store.isRuntimeInUse("renpy"))

        store.runningGames = ["2": 99999]
        #expect(store.isRuntimeInUse("nwjs"))
        #expect(store.isRuntimeInUse("tyrano"))
        #expect(!store.isRuntimeInUse("mkxpz"))
    }

    @Test("批量连续核对队列按序推进并跳过已删除项，结束后关闭弹窗")
    func batchManualRJQueueAdvancesAndSkipsMissingGames() async throws {
        let games = [
            GameRecord(id: "1", gameTitle: "A", gamePath: "/tmp/a/Game.exe", gameEngine: "nwjs"),
            GameRecord(id: "3", gameTitle: "C", gamePath: "/tmp/c/Game.exe", gameEngine: "nwjs"),
        ]
        let (dir, store) = try await makeStoreWithGames(games)
        defer { try? FileManager.default.removeItem(at: dir) }

        store.beginBatchManualRJQueue(gameIds: ["1", "2", "3"])
        #expect(store.manualRJFor == "1")
        #expect(store.manualRJQueueProgress?.current == 1)
        #expect(store.manualRJQueueProgress?.total == 2)
        #expect(store.consumeManualRJAutoSearch() == true)
        #expect(store.consumeManualRJAutoSearch() == false)

        store.advanceManualRJQueue()
        #expect(store.manualRJFor == "3")
        #expect(store.manualRJQueueProgress?.current == 2)
        #expect(store.consumeManualRJAutoSearch() == true)

        store.advanceManualRJQueue()
        #expect(store.manualRJFor == nil)
        #expect(store.manualRJQueueProgress == nil)
    }

    @Test("finishPlaySession 更新游玩统计，且不向已删除游戏写回")
    func finishPlaySessionWritesOnlyForExistingGame() async throws {
        let games = [
            GameRecord(id: "1", gameTitle: "A", gamePath: "/tmp/a/Game.exe", gameEngine: "nwjs"),
        ]
        let (dir, store) = try await makeStoreWithGames(games)
        defer { try? FileManager.default.removeItem(at: dir) }

        let now = Date()
        store.playSessionStarts["1"] = now.addingTimeInterval(-180)
        store.finishPlaySession(gameID: "1", endedAt: now)
        #expect(store.playStats["1"]?.totalSeconds == 180)
        #expect(store.playStats["1"]?.sessions == 1)

        // 已删除的游戏不写回 play-stats.json。
        store.playSessionStarts["999"] = now.addingTimeInterval(-120)
        store.finishPlaySession(gameID: "999", endedAt: now)
        #expect(store.playStats["999"] == nil)
    }

    @Test("翻译会话未应用改动状态由已注入基线派生，改动与还原都自动准确反映")
    func assistanceUnappliedChangesDerivedFromAppliedBaseline() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("assist-unapplied-" + UUID().uuidString)
        let gameDir = dir.appendingPathComponent("mv-game")
        let dataSub = gameDir.appendingPathComponent("www/data")
        let jsSub = gameDir.appendingPathComponent("www/js")
        try FileManager.default.createDirectory(at: dataSub, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: jsSub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        try Data("{\"main\":\"www/index.html\"}".utf8).write(to: gameDir.appendingPathComponent("package.json"))
        try Data("<html><body><script src=\"js/main.js\"></script></body></html>".utf8)
            .write(to: gameDir.appendingPathComponent("www/index.html"))
        try Data("console.log('ok');".utf8).write(to: jsSub.appendingPathComponent("main.js"))
        try Data("// mv core".utf8).write(to: jsSub.appendingPathComponent("rpg_core.js"))
        try Data("{\"gameTitle\":\"Test\"}".utf8).write(to: dataSub.appendingPathComponent("System.json"))

        let game = GameRecord(
            id: "1", gameTitle: "MV Test",
            gamePath: gameDir.appendingPathComponent("package.json").path,
            gameEngine: "nwjs")
        try #require(JSONStore.save(GameMap(games: ["1": game]), to: dir.appendingPathComponent("games.json")) == nil)

        let store = AppStore()
        store.ownsInterfaceLanguage = false
        await store.load(dataDirectory: dir.path)

        let session = store.assistanceSession(for: game)
        #expect(!session.installed)
        #expect(!session.hasUnappliedChanges)

        session.options.translation = true
        session.apply()
        #expect(session.error == nil)
        #expect(session.installed)
        #expect(!session.hasUnappliedChanges)

        session.options.fontScale = 0.88
        #expect(session.hasUnappliedChanges)

        session.options.fontScale = 0.92
        #expect(!session.hasUnappliedChanges)

        session.options.fontScale = 0.88
        session.apply()
        #expect(!session.hasUnappliedChanges)

        // 一键开启修改器保留翻译状态；单独关闭修改器保留翻译；两者均关闭时自动彻底还原。
        session.setCheatsEnabled(true)
        #expect(session.error == nil)
        #expect(session.isTranslationActive)
        #expect(session.isCheatsActive)

        session.setCheatsEnabled(false)
        #expect(session.error == nil)
        #expect(session.isTranslationActive)
        #expect(!session.isCheatsActive)
        #expect(session.installed)

        session.setTranslationEnabled(false)
        #expect(session.error == nil)
        #expect(!session.isTranslationActive)
        #expect(!session.isCheatsActive)
        #expect(!session.installed)
    }

    @Test("书架键盘方向键在网格与列表模式下正确步进与边界钳位")
    func galleryKeyboardNavigationStepsAndClamps() {
        #expect(LibraryGalleryNavigation.nextIndex(current: nil, direction: .down, count: 5, columns: 3) == 0)
        #expect(LibraryGalleryNavigation.nextIndex(current: nil, direction: .up, count: 5, columns: 3) == 4)
        #expect(LibraryGalleryNavigation.nextIndex(current: 0, direction: .right, count: 5, columns: 3) == 1)
        #expect(LibraryGalleryNavigation.nextIndex(current: 1, direction: .down, count: 5, columns: 3) == 4)
        #expect(LibraryGalleryNavigation.nextIndex(current: 4, direction: .down, count: 5, columns: 3) == 4)
        #expect(LibraryGalleryNavigation.nextIndex(current: 4, direction: .up, count: 5, columns: 3) == 1)
        #expect(LibraryGalleryNavigation.nextIndex(current: 0, direction: .left, count: 5, columns: 3) == 0)
        #expect(LibraryGalleryNavigation.nextIndex(current: 1, direction: .down, count: 5, columns: 1) == 2)
        #expect(LibraryGalleryNavigation.nextIndex(current: nil, direction: .down, count: 0, columns: 3) == nil)
    }

    @Test("全局 Toast 自动消失，且新提示会覆盖旧定时器不会提前消失")
    func globalToastAutoDismissesAndSupersedesPreviousTimer() async throws {
        let store = AppStore()
        store.ownsInterfaceLanguage = false
        store.showToast("第一条", durationSeconds: 0.08)
        #expect(store.toast?.text == "第一条")
        try await Task.sleep(for: .milliseconds(40))
        store.showToast("第二条", durationSeconds: 0.25)
        try await Task.sleep(for: .milliseconds(80))
        // 第一条的旧定时器已取消，此时第二条必须仍在显示。
        #expect(store.toast?.text == "第二条")
        try await Task.sleep(for: .milliseconds(240))
        #expect(store.toast == nil)
    }
}

@Suite("AI 与搜索接口连通性测试")
struct ServiceConnectionProbeTests {

    private func response(url: URL, status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
    }

    @Test("MetadataAIService.testConnection 校验返回结构并返回耗时")
    func metadataAIConnectionProbeValidatesShape() async throws {
        var settings = MetadataAPISettings()
        settings.endpoint = "https://example.test/v1/chat/completions"
        settings.model = "gpt-test"
        settings.mode = .chat

        let okService = MetadataAIService(settings: settings, key: "sk-test") { request in
            let body = Data("{\"choices\":[{\"message\":{\"content\":\"OK\"}}]}".utf8)
            return (body, response(url: request.url!, status: 200))
        }
        let ms = try await okService.testConnection()
        #expect(ms >= 1)

        let badShapeService = MetadataAIService(settings: settings, key: "sk-test") { request in
            let body = Data("{\"unexpected\":true}".utf8)
            return (body, response(url: request.url!, status: 200))
        }
        await #expect(throws: MetadataFailure.self) {
            _ = try await badShapeService.testConnection()
        }
    }

    @Test("MetadataSearchService.testConnection 验证结果路径并处理 401 鉴权失败")
    func metadataSearchConnectionProbeValidatesResultsPath() async throws {
        var settings = MetadataSearchSettings()
        settings.provider = .searxng
        settings.endpoint = "https://search.example.test/search"

        let okService = MetadataSearchService(settings: settings, key: "") { request in
            let body = Data("{\"results\":[{\"title\":\"T\",\"url\":\"https://example.com\"}]}".utf8)
            return (body, response(url: request.url!, status: 200))
        }
        let probe = try await okService.testConnection()
        #expect(probe.latencyMs >= 1)
        #expect(probe.resultCount == 1)

        let unauthService = MetadataSearchService(settings: settings, key: "bad") { request in
            return (Data("{}".utf8), response(url: request.url!, status: 401))
        }
        await #expect(throws: MetadataFailure.self) {
            _ = try await unauthService.testConnection()
        }
    }

    @Test("TranslationService.testConnection 验证响应体与 HTTP 状态")
    func translationConnectionProbeValidatesResponse() async throws {
        var settings = TranslationServiceSettings()
        settings.endpoint = "https://translate.example.test/v1/chat/completions"
        settings.model = "tr-test"

        let okService = TranslationService(settings: settings, key: "k") { request in
            let body = Data("{\"choices\":[{\"message\":{\"content\":\"OK\"}}]}".utf8)
            return (body, response(url: request.url!, status: 200))
        }
        let ms = try await okService.testConnection()
        #expect(ms >= 1)

        let failService = TranslationService(settings: settings, key: "k") { request in
            return (Data("{}".utf8), response(url: request.url!, status: 403))
        }
        await #expect(throws: TranslationHTTPFailure.self) {
            _ = try await failService.testConnection()
        }
    }
}
