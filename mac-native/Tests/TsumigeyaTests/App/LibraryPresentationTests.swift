import Foundation
import Testing
@testable import TsumigeyaCore
@testable import TsumigeyaApp

@Suite("旧显示设置兼容与文字资料内存缓存", .serialized)
@MainActor
struct LibraryPresentationTests {
    private func fixture() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("library-cache-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let game = GameRecord(id: "1", gameTitle: "VISIBLE GAME TITLE", gamePath: "/示例/Game.exe", gameEngine: "nwjs")
        try #require(JSONStore.save(GameMap(games: ["1": game]), to: directory.appendingPathComponent("games.json")) == nil)
        return directory
    }

    private func meta(_ title: String = "作品标题") -> GameDlsiteMeta {
        GameDlsiteMeta(work: DlsiteWork(rj: "RJ123456", title: title, coverUrl: "https://img.dlsite.jp/cover.jpg",
                                      fetchedAt: "test", sampleImageURLs: ["https://img.dlsite.jp/preview.jpg"]))
    }

    @Test("旧显示设置不隐藏内容或限制操作，保存其他设置仍保留历史与未知字段", arguments: [true, false])
    func legacySettingsAreInert(listView: Bool) async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let settingsURL = directory.appendingPathComponent("global-settings.json")
        let legacy: [String: JSONValue] = ["privacyMode": .bool(true), "privacyHideTitles": .bool(true),
            "showAdultCovers": .bool(false), "listView": .bool(listView), "future": .object(["keep": .int(7)])]
        try #require(JSONStore.save(legacy, to: settingsURL) == nil)
        try #require(GameMetaStore.save(dataDir: directory.path, gameId: "1", meta: meta()) == nil)
        let gamesURL = directory.appendingPathComponent("games.json")
        let gamesBefore = try Data(contentsOf: gamesURL)
        let metaBefore = GameMetaStore.load(dataDir: directory.path, gameId: "1")
        let store = AppStore()
        await store.load(dataDirectory: directory.path)
        let game = try #require(store.games.first)
        #expect(store.displayTitle(for: game) == game.gameTitle)
        #expect(store.artworkURL(for: game)?.absoluteString == "https://img.dlsite.jp/cover.jpg")
        #expect(store.artworkURL(for: game, preferPreview: true)?.absoluteString == "https://img.dlsite.jp/preview.jpg")
        #expect(!SettingsGroups.settingsKeys.contains { ["privacyMode", "privacyHideTitles", "listView"].contains($0.rawValue) })
        store.setSetting(.deletionConfirmation, .bool(false))
        let saved = try #require(JSONStore.load([String: JSONValue].self, from: settingsURL).value)
        for (key, value) in legacy { #expect(saved[key] == value) }
        let restarted = AppStore()
        await restarted.load(dataDirectory: directory.path)
        for (key, value) in legacy { #expect(restarted.settings[key] == value) }
        #expect(try Data(contentsOf: gamesURL) == gamesBefore)
        #expect(GameMetaStore.load(dataDir: directory.path, gameId: "1") == metaBefore)
        let saves = directory.appendingPathComponent("saves")
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        let session = store.saveSession(for: game)
        session.setDirectory(saves.path)
        #expect(session.message?.isError == false)
        #expect(store.game(id: "1")?.saveDirectoryOverride == saves.path)
    }

    @Test("界面重复查询已知与缺失资料都不重读文件，显式重载后才更新快照")
    func metadataReadsStayInMemory() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore()
        try #require(GameMetaStore.save(dataDir: directory.path, gameId: "1", meta: meta("原资料")) == nil)
        await store.load(dataDirectory: directory.path)
        try #require(GameMetaStore.save(dataDir: directory.path, gameId: "1", meta: meta("外部新资料")) == nil)
        try #require(GameMetaStore.save(dataDir: directory.path, gameId: "2", meta: meta("外部新增")) == nil)
        for _ in 0..<100 {
            #expect(store.meta(for: "1")?.work.title == "原资料")
            #expect(store.meta(for: "2") == nil)
        }
        await store.load(dataDirectory: directory.path)
        #expect(store.meta(for: "1")?.work.title == "外部新资料")
        #expect(store.meta(for: "2")?.work.title == "外部新增")
    }

    @Test("失败写入不污染内存；更新记录不会丢资料；删除后编号复用不继承旧资料")
    func metadataMutationBoundaries() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore()
        await store.load(dataDirectory: directory.path)
        #expect(store.updateMeta(gameId: "1", meta: meta("已保存")))
        #expect(store.updateGame(id: "1", title: "新名称", engine: "nwjs", gameArgs: [:]))
        #expect(store.meta(for: "1")?.work.title == "已保存")
        let file = directory.appendingPathComponent("library-meta.json")
        let before = try Data(contentsOf: file)
        try Data("broken".utf8).write(to: file)
        #expect(!store.updateMeta(gameId: "1", meta: meta("不应进入内存")))
        #expect(store.meta(for: "1")?.work.title == "已保存")
        try before.write(to: file)
        store.deleteGame(id: "1")
        #expect(store.meta(for: "1") == nil)
        #expect(store.addGame(title: "替换游戏", folder: directory.path, engine: "nwjs"))
        #expect(store.games.first?.id == "1")
        #expect(store.meta(for: "1") == nil)
    }

    @Test("单页入库自动避开通用子目录名，且重复目录冲突显示已有游戏标题")
    func intakeTitleSuggestionAndConflictLabel() async throws {
        #expect(AddGameWizard.suggestedTitle(forFolder: "/Users/test/Games/云海边境/GameData") == "云海边境")
        #expect(AddGameWizard.suggestedTitle(forFolder: "/Users/test/Games/云海边境/www") == "云海边境")
        #expect(AddGameWizard.suggestedTitle(forFolder: "/Users/test/Games/云海边境") == "云海边境")

        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore()
        store.ownsInterfaceLanguage = false
        await store.load(dataDirectory: directory.path)
        let candidate = LibraryIntake.Candidate(folder: "/示例", title: "重复项", engine: "nwjs")
        let conflict = try #require(store.intakeConflict(candidate))
        #expect(conflict.contains("VISIBLE GAME TITLE"))
    }

    @Test("会话级封面模糊开关不写入旧设置文件，且复用运行时正确映射")
    func coverBlurIsEphemeralAndRuntimeMapping() async throws {
        let directory = try fixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore()
        store.ownsInterfaceLanguage = false
        await store.load(dataDirectory: directory.path)
        #expect(!store.isCoverBlurEnabled)
        store.toggleCoverBlur()
        #expect(store.isCoverBlurEnabled)
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("global-settings.json").path))
        #expect(store.effectiveRuntimeFolder(for: "tyrano") == "nwjs")
        #expect(store.gameCount(usingEngine: "nwjs") == 1)
    }
}
