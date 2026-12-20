import Foundation
import Testing

@testable import TsumigeyaCore

@Suite("Bangumi 元数据、游玩状态笔记与 XP3 台词提取")
struct BangumiAndUserNotesTests {

    @Test("DirectWorkReference 自动识别 Bangumi 链接与 bgm: 编号")
    func detectBangumiReference() {
        #expect(DirectWorkReference.detect("bgm:12345") == .bangumi(id: "12345"))
        #expect(DirectWorkReference.detect("https://bgm.tv/subject/302418") == .bangumi(id: "302418"))
        #expect(DirectWorkReference.detect("https://bangumi.tv/subject/98765") == .bangumi(id: "98765"))
    }

    @Test("Bangumi Subject JSON 解析中文标题、社团、标签与封面")
    func parseBangumiSubjectJSON() throws {
        let json = """
        {
          "id": 302418,
          "name": "テスト作品",
          "name_cn": "测试作品中文名",
          "summary": "这是一段中文简介。",
          "date": "2024-08-15",
          "images": { "large": "https://lain.bgm.tv/pic/cover/l/aa/bb/302418.jpg" },
          "tags": [ { "name": "RPG" }, { "name": "同人" } ],
          "infobox": [ { "key": "开发", "value": "测试社团" } ]
        }
        """
        let work = try NativeMetadataService.parseBangumiSubject(
            Data(json.utf8), id: "302418", language: .simplifiedChinese
        )
        #expect(work.source == "bangumi")
        #expect(work.externalID == "302418")
        #expect(work.title == "测试作品中文名")
        #expect(work.titleSub == "テスト作品")
        #expect(work.circle == "测试社团")
        #expect(work.workType == "RPG")
        #expect(work.coverUrl == "https://lain.bgm.tv/pic/cover/l/aa/bb/302418.jpg")
        #expect(work.sourceURLs == ["https://bgm.tv/subject/302418"])
    }

    @Test("GameUserNotesStore 原子保存、保留顶层未知字段且不覆盖损坏原件")
    func userNotesStoreSafety() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("tsmg-notes-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let file = URL(fileURLWithPath: GameUserNotesStore.filePath(dataDir: dir.path))
        try Data("{\"customTop\":\"keep-me\",\"notes\":{}}".utf8).write(to: file)

        let entry = GameUserNote(status: .playing, rating: 5, note: "第三章 Boss 弱火", updatedAt: "2026-12-20T00:00:00Z")
        #expect(GameUserNotesStore.save(gameID: "42", entry: entry, dataDir: dir.path))

        let loaded = GameUserNotesStore.loadAll(dataDir: dir.path)
        #expect(loaded["42"]?.status == .playing)
        #expect(loaded["42"]?.rating == 5)
        #expect(loaded["42"]?.note == "第三章 Boss 弱火")

        // 保留顶层未知字段
        let rawText = try String(contentsOf: file, encoding: .utf8)
        #expect(rawText.contains("keep-me"))

        // 损坏原件不覆盖
        let broken = Data("{not-valid-json".utf8)
        try broken.write(to: file)
        #expect(!GameUserNotesStore.save(gameID: "99", entry: entry, dataDir: dir.path))
        #expect(try Data(contentsOf: file) == broken)
    }

    @Test("KiriKiriAssistanceModule 支持直接从 data.xp3 提取未加密 .ks 台词")
    func kirikiriExtractsFromXP3() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("tsmg-krkr-extract-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let ks = Data("*start\n[cm]\n勇者は旅に出た。[p]\n".utf8)
        let xp3 = try XP3Archive.pack(files: [("scenario/first.ks", ks, true)])
        try xp3.write(to: dir.appendingPathComponent("data.xp3"))

        let project = try #require(try AssistanceProject.detect(folder: dir.path))
        #expect(project.engine == .kirikiri)
        let entries = try AdditionalTextExtractor.extract(project)
        #expect(entries.contains { $0.source.contains("勇者は旅に出た。") })
    }
}
