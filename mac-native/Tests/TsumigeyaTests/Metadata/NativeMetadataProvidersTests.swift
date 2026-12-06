import Foundation
import Testing
@testable import TsumigeyaCore
@testable import TsumigeyaApp

@Suite("多源原生刮削（Steam / VNDB / itch.io）与本地封面", .serialized)
struct NativeMetadataProvidersTests {
    @Test("链接与编号跨平台自动识别")
    func directReferenceDetection() {
        #expect(DirectWorkReference.detect("RJ331590") == .dlsite(rj: "RJ331590", category: nil))
        #expect(DirectWorkReference.detect("VJ01001234") == .dlsite(rj: "VJ01001234", category: nil))
        #expect(DirectWorkReference.detect("https://store.steampowered.com/app/620/Portal_2/") == .steam(appID: "620"))
        #expect(DirectWorkReference.detect("steam:123456") == .steam(appID: "123456"))
        #expect(DirectWorkReference.detect("v17") == .vndb(id: "v17"))
        #expect(DirectWorkReference.detect("https://vndb.org/v2002") == .vndb(id: "v2002"))
        #expect(DirectWorkReference.detect("https://author.itch.io/my-game") == .itch(url: "https://author.itch.io/my-game"))
        #expect(DirectWorkReference.detect("https://itch.io/games") == nil)
        #expect(DirectWorkReference.detect("普通游戏名字") == nil)
    }

    @Test("从游戏目录自动识别 steam_appid.txt")
    func detectSteamAppIDFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("steam-id-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "413150\n".write(to: dir.appendingPathComponent("steam_appid.txt"), atomically: true, encoding: .utf8)
        #expect(DirectWorkReference.detectSteamAppID(inGamePath: dir.appendingPathComponent("Game.exe").path) == "413150")
    }

    @Test("Steam 搜索与详情解析")
    func steamSearchAndDetail() async throws {
        let searchJSON = #"{"items":[{"id":413150,"name":"Stardew Valley","tiny_image":"https://shared.akamai.steamstatic.com/tiny.jpg"}]}"#
        let detailJSON = """
        {
          "413150": {
            "success": true,
            "data": {
              "name": "星露谷物语",
              "developers": ["ConcernedApe"],
              "publishers": ["ConcernedApe"],
              "header_image": "https://shared.akamai.steamstatic.com/header.jpg",
              "short_description": "乡村生活模拟 RPG。",
              "about_the_game": "<p>继承爷爷的农场，开启新生活。</p>",
              "release_date": {"date": "2016 年 2 月 26 日"},
              "genres": [{"id": "3", "description": "角色扮演"}, {"id": "28", "description": "模拟"}],
              "supported_languages": "English, Simplified Chinese, Japanese",
              "platforms": {"windows": true, "mac": true, "linux": true},
              "screenshots": [{"path_full": "https://shared.akamai.steamstatic.com/s1.jpg"}]
            }
          }
        }
        """
        let service = NativeMetadataService(transport: { request in
            let body = request.url?.path.contains("storesearch") == true ? searchJSON : detailJSON
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, minIntervalMs: 0)

        let hits = try await service.search(provider: .steam, keyword: "Stardew", language: .simplifiedChinese)
        #expect(hits.count == 1)
        #expect(hits.first?.externalID == "413150")

        let work = try await service.fetch(provider: .steam, externalID: "413150", language: .simplifiedChinese)
        #expect(work.source == "steam")
        #expect(work.isExternal)
        #expect(work.isNativeDirectSource)
        #expect(work.title == "星露谷物语")
        #expect(work.circle == "ConcernedApe")
        #expect(work.workType == "RPG")
        #expect(work.tags == ["角色扮演", "模拟"])
        #expect(work.languages.contains("CHI_HANS"))
        #expect(work.sampleImageURLs == ["https://shared.akamai.steamstatic.com/s1.jpg"])
        #expect(work.supportedSystems == "Windows / macOS / Linux")
    }

    @Test("VNDB 搜索与详情解析（清洗 BBCode 并过滤剧透标签）")
    func vndbSearchAndDetail() async throws {
        let searchJSON = #"{"results":[{"id":"v17","title":"Ever17","alttitle":"Ever17 -the out of infinity-","released":"2002-08-29","image":{"url":"https://t.vndb.org/cv/1.jpg"},"developers":[{"name":"KID"}]}]}"#
        let detailJSON = """
        {
          "results": [{
            "id": "v17",
            "title": "Ever17",
            "alttitle": "Ever17 -the out of infinity-",
            "titles": [
              {"lang": "ja", "title": "Ever17 -the out of infinity-", "official": true},
              {"lang": "zh-Hans", "title": "时空轮回", "official": true}
            ],
            "released": "2002-08-29",
            "description": "[b]海底乐园[/b]的[url=https://vndb.org/v17]悬疑故事[/url]。[spoiler]剧透内容[/spoiler]",
            "image": {"url": "https://t.vndb.org/cv/1.jpg"},
            "screenshots": [{"url": "https://t.vndb.org/sf/1.jpg"}],
            "developers": [{"name": "KID"}],
            "languages": ["ja", "zh-Hans", "en"],
            "platforms": ["win"],
            "tags": [
              {"name": "Sci-Fi", "spoiler": 0, "rating": 2.9},
              {"name": "Plot Twist", "spoiler": 2, "rating": 3.0}
            ]
          }]
        }
        """
        let service = NativeMetadataService(transport: { request in
            let bodyText = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            let resp = bodyText.contains("searchrank") ? searchJSON : detailJSON
            return (Data(resp.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, minIntervalMs: 0)

        let hits = try await service.search(provider: .vndb, keyword: "Ever17", language: .simplifiedChinese)
        #expect(hits.first?.externalID == "v17")

        let work = try await service.fetch(provider: .vndb, externalID: "v17", language: .simplifiedChinese)
        #expect(work.source == "vndb")
        #expect(work.title == "时空轮回")
        #expect(work.titleSub == "Ever17 -the out of infinity-")
        #expect(work.workType == "ADV")
        #expect(work.description == "海底乐园的悬疑故事。")
        #expect(work.tags == ["Sci-Fi"])
        #expect(work.languages.contains("CHI_HANS"))
    }

    @Test("itch.io 搜索与作品页解析")
    func itchSearchAndDetail() throws {
        let searchHTML = """
        <div class="game_cell">
          <img data-lazy_src="https://img.itch.zone/a.png">
          <a class="title game_link" href="https://studio.itch.io/forest-tale">Forest Tale</a>
          <div class="game_author"><a href="https://studio.itch.io">Forest Studio</a></div>
        </div>
        """
        let hits = NativeMetadataService.parseItchSearchHTML(searchHTML)
        #expect(hits.count == 1)
        #expect(hits.first?.externalID == "https://studio.itch.io/forest-tale")
        #expect(hits.first?.subtitle == "Forest Studio")

        let detailHTML = """
        <html><head>
        <meta property="og:title" content="Forest Tale by Forest Studio">
        <meta property="og:image" content="https://img.itch.zone/cover.png">
        <script type="application/ld+json">{"@type":"VideoGame","name":"Forest Tale","author":{"name":"Forest Studio"},"genre":"Role Playing","datePublished":"2025-01-10","description":"A cozy indie RPG."}</script>
        </head><body>
        <a data-image_lightbox="true" href="https://img.itch.zone/shot1.png">shot</a>
        </body></html>
        """
        let work = try NativeMetadataService.parseItchDetailHTML(detailHTML, pageURL: "https://studio.itch.io/forest-tale")
        #expect(work.source == "itch")
        #expect(work.title == "Forest Tale")
        #expect(work.circle == "Forest Studio")
        #expect(work.workType == "RPG")
        #expect(work.sampleImageURLs == ["https://img.itch.zone/shot1.png"])
    }

    @Test("本地封面按魔数校验、防路径穿越，并在删除游戏时同步清理")
    @MainActor
    func localCoverLifecycle() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("local-cover-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // 非法数据与路径穿越均拒绝
        #expect(throws: MetadataFailure.self) {
            _ = try LocalCoverStore.save(data: Data("not an image".utf8), dataDir: dir.path, gameId: "1")
        }
        #expect(LocalCoverStore.fileURL(for: "local-cover://../games.json", dataDir: dir.path) == nil)

        // 最小合法 PNG 头（超过 12 字节）
        let fakePNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52])
        let imgFile = dir.appendingPathComponent("pick.png")
        try fakePNG.write(to: imgFile)

        let game = GameRecord(id: "1", gameTitle: "本地游戏", gamePath: "/fixture/Game.exe", gameEngine: "nwjs")
        try #require(JSONStore.save(GameMap(games: ["1": game]), to: dir.appendingPathComponent("games.json")) == nil)

        let store = AppStore()
        await store.load(dataDirectory: dir.path)
        #expect(store.setLocalCover(gameId: "1", fileURL: imgFile))
        let coverAddr = try #require(store.meta(for: "1")?.work.coverUrl)
        #expect(LocalCoverStore.isLocalCover(coverAddr))
        let savedGame = try #require(store.game(id: "1"))
        let resolvedURL = try #require(store.artworkURL(for: savedGame))
        #expect(resolvedURL.isFileURL)
        #expect(FileManager.default.fileExists(atPath: resolvedURL.path))

        // 删除游戏时同步删除本地封面文件
        store.deleteGame(id: "1")
        #expect(!FileManager.default.fileExists(atPath: resolvedURL.path))
    }

    @Test("批量任务遇到 steam_appid.txt 自动免 AI 直连补全")
    @MainActor
    func batchAutoFetchesSteamAppID() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("batch-steam-" + UUID().uuidString)
        let gameDir = dir.appendingPathComponent("MySteamGame")
        try FileManager.default.createDirectory(at: gameDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "620".write(to: gameDir.appendingPathComponent("steam_appid.txt"), atomically: true, encoding: .utf8)

        let detailJSON = #"{"620":{"success":true,"data":{"name":"Portal 2","developers":["Valve"],"header_image":"https://shared.akamai.steamstatic.com/p2.jpg","genres":[{"id":"25","description":"Adventure"}]}}}"#
        let native = NativeMetadataService(transport: { req in
            (Data(detailJSON.utf8), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, minIntervalMs: 0)

        let record = GameRecord(id: "1", gameTitle: "MySteamGame", gamePath: gameDir.appendingPathComponent("Game.exe").path, gameEngine: "wine")
        try #require(JSONStore.save(GameMap(games: ["1": record]), to: dir.appendingPathComponent("games.json")) == nil)

        let store = AppStore(nativeMetadataService: native)
        await store.load(dataDirectory: dir.path)
        store.prepareBatchMeta(refreshAssociated: false)
        store.startBatchMeta()
        let end = ContinuousClock.now.advanced(by: .seconds(4))
        while store.batchMetaRunning && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        #expect(store.batchMetaItems.first?.state == .saved)
        #expect(store.meta(for: "1")?.work.source == "steam")
        #expect(store.game(id: "1")?.gameTitle == "Portal 2")
    }
}
