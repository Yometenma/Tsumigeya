import Foundation
import Testing
@testable import TsumigeyaCore

@Suite("扩展引擎修改器测试")
struct ExtendedTrainerTests {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tsmg-ext-trainer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("EasyRPG .lsd 无损读写：修改金钱/物品/角色/变量/开关并保留未知 chunk 与原始备份")
    func easyRPGSaveRoundTrip() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // 构造 LcfSaveData：包含 100(Title), 101(System), 108(Actor), 109(Inventory), 999(未知 chunk)
        var raw: [UInt8] = []
        LCF.writeHeader("LcfSaveData", to: &raw)

        // Chunk 100: Title
        var titleChunk: [UInt8] = []
        LCF.writeChunk(id: 11, payload: Array("Alex".utf8), to: &titleChunk)
        LCF.writeChunk(id: 12, payload: LCF.encodeInt(5), to: &titleChunk)
        LCF.writeChunk(id: 13, payload: LCF.encodeInt(120), to: &titleChunk)
        titleChunk.append(0)
        LCF.writeChunk(id: 100, payload: titleChunk, to: &raw)

        // Chunk 101: System (2 switches, 2 variables, plus unknown field 88)
        var sysChunk: [UInt8] = []
        LCF.writeChunk(id: 31, payload: LCF.encodeInt(2), to: &sysChunk)
        LCF.writeChunk(id: 32, payload: [1, 0], to: &sysChunk)
        LCF.writeChunk(id: 33, payload: LCF.encodeInt(2), to: &sysChunk)
        LCF.writeChunk(id: 34, payload: [10, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF], to: &sysChunk) // 10, -1
        LCF.writeChunk(id: 88, payload: [0xDE, 0xAD], to: &sysChunk)
        sysChunk.append(0)
        LCF.writeChunk(id: 101, payload: sysChunk, to: &raw)

        // Chunk 108: Actors (1 actor id=1)
        var actorChunk: [UInt8] = []
        LCF.writeInt(1, to: &actorChunk)
        LCF.writeInt(1, to: &actorChunk)
        LCF.writeChunk(id: 1, payload: Array("Hero".utf8), to: &actorChunk)
        LCF.writeChunk(id: 31, payload: LCF.encodeInt(5), to: &actorChunk)
        LCF.writeChunk(id: 71, payload: LCF.encodeInt(120), to: &actorChunk)
        actorChunk.append(0)
        LCF.writeChunk(id: 108, payload: actorChunk, to: &raw)

        // Chunk 109: Inventory (gold=500, item#3 x 2)
        var invChunk: [UInt8] = []
        LCF.writeChunk(id: 11, payload: LCF.encodeInt(1), to: &invChunk)
        LCF.writeChunk(id: 12, payload: [3, 0], to: &invChunk)
        LCF.writeChunk(id: 13, payload: [2], to: &invChunk)
        LCF.writeChunk(id: 21, payload: LCF.encodeInt(500), to: &invChunk)
        invChunk.append(0)
        LCF.writeChunk(id: 109, payload: invChunk, to: &raw)

        // 未知 chunk 999
        let unknownPayload: [UInt8] = [0x01, 0x02, 0x03, 0x04]
        LCF.writeChunk(id: 999, payload: unknownPayload, to: &raw)
        raw.append(0)

        let saveURL = dir.appendingPathComponent("Save01.lsd")
        let originalData = Data(raw)
        try originalData.write(to: saveURL)

        let slots = EasyRPGSaveEditor.listSlots(in: dir)
        #expect(slots.count == 1)
        #expect(slots[0].heroName == "Alex")
        #expect(slots[0].heroLevel == 5)

        var loaded = try EasyRPGSaveEditor.load(url: saveURL)
        #expect(loaded.gold == 500)
        #expect(loaded.switches.count == 2 && loaded.switches[0].value == true && loaded.switches[1].value == false)
        #expect(loaded.variables.count == 2 && loaded.variables[0].value == 10 && loaded.variables[1].value == -1)
        #expect(loaded.actors.count == 1 && loaded.actors[0].hp == 120)
        #expect(loaded.items.count == 1 && loaded.items[0].itemID == 3 && loaded.items[0].count == 2)

        // 运行中拒绝写入
        #expect(throws: Error.self) {
            try EasyRPGSaveEditor.save(loaded, running: true)
        }

        // 修改并保存
        loaded.gold = 99999
        loaded.switches[1].value = true
        loaded.variables[0].value = 777
        loaded.actors[0].hp = 999
        loaded.items[0].count = 50
        try EasyRPGSaveEditor.save(loaded, running: false)

        // 验证备份生成且保留原始字节
        let bakURL = Backup.path(for: saveURL)
        #expect(try Data(contentsOf: bakURL) == originalData)

        // 重新解析验证
        let reloaded = try EasyRPGSaveEditor.load(url: saveURL)
        #expect(reloaded.gold == 99999)
        #expect(reloaded.switches[1].value == true)
        #expect(reloaded.variables[0].value == 777)
        #expect(reloaded.actors[0].hp == 999)
        #expect(reloaded.items[0].count == 50)
        // 验证未知 chunk 999 仍完好保留
        #expect(reloaded.rawTopChunks.contains(where: { $0.id == 999 && $0.payload == unknownPayload }))
    }

    @Test("EasyRPG 启动计划支持 testPlay 追加 --test-play")
    func easyRPGTestPlayFlag() {
        let ctx = LaunchContext(
            folder: "/tmp/game",
            gamePath: "/tmp/game",
            gameArgs: ["testPlay": .bool(true), "fullscreen": .bool(true)],
            gameTitle: "Test",
            dataDir: "/tmp/data",
            arch: "arm64"
        )
        let result = LaunchPlanner.plan(engine: "easyrpg", context: ctx, fileExists: { $0.contains("EasyRPG") })
        guard case .success(let plan) = result else {
            Issue.record("预期构造成功")
            return
        }
        #expect(plan.args.contains("--test-play"))
        #expect(plan.args.contains("--fullscreen"))
    }

    @Test("NScripter gloval.sav 解析、别名提取与无损写回")
    func nscripterGlobalSaveRoundTrip() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // 写入带 numalias 的脚本
        let script = """
        *define
        numalias affinity,200
        numalias gold,201
        game
        *start
        end
        """
        try script.data(using: .utf8)!.write(to: dir.appendingPathComponent("0.txt"))

        // 构造 2 个全局变量 (%200 = 42, $200 = ""; %201 = 1000, $201 = "hero") + 尾字节
        var raw: [UInt8] = [
            0x00, 0x00, 0x00, 42, 0x00,
            0x00, 0x00, 0x03, 0xE8, 0x22, 0x68, 0x65, 0x72, 0x6F, 0x22,
        ]
        let saveURL = dir.appendingPathComponent("gloval.sav")
        try Data(raw).write(to: saveURL)

        let aliases = NScripterSaveEditor.extractAliases(in: dir)
        #expect(aliases.numAliases[200] == "affinity")
        #expect(aliases.numAliases[201] == "gold")

        var loaded = try NScripterSaveEditor.loadGlobalSave(url: saveURL, aliases: aliases, encoding: .utf8)
        #expect(loaded.entries.count == 2)
        #expect(loaded.entries[0].alias == "affinity")
        #expect(loaded.entries[0].numValue == 42)
        #expect(loaded.entries[1].numValue == 1000)
        #expect(loaded.entries[1].strValue == "hero")

        loaded.entries[0].numValue = 999
        loaded.entries[1].strValue = "vip"
        try NScripterSaveEditor.save(loaded, running: false)

        let reloaded = try NScripterSaveEditor.loadGlobalSave(url: saveURL, aliases: aliases, encoding: .utf8)
        #expect(reloaded.entries[0].numValue == 999)
        #expect(reloaded.entries[1].strValue == "vip")
        #expect(FileManager.default.fileExists(atPath: Backup.path(for: saveURL).path))
    }

    @Test("KiriKiri 模块检测、安装与安全还原")
    func kirikiriAssistanceInstallAndRestore() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        try Data("XP3DUMMY".utf8).write(to: dir.appendingPathComponent("data.xp3"))
        let project = try AssistanceProject.detect(folder: dir.path)
        #expect(project.engine == .kirikiri)
        #expect(project.usesFileBridge == true)

        try AssistanceInstaller.configure(project, options: .init(translation: false, cheats: true), running: false)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("afterinit.tjs").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".tsumigeya-assist/kirikiri.tjs").path))

        try AssistanceInstaller.restore(project, running: false)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("afterinit.tjs").path))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(".tsumigeya-assist").path))
    }

    @Test("通用 Web / HTML5 模块检测、安装与还原（且不抢占 MV/MZ）")
    func genericWebAssistanceInstallAndRestore() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let html = "<!doctype html><html><body><canvas></canvas></body></html>"
        try Data(html.utf8).write(to: dir.appendingPathComponent("index.html"))

        let project = try AssistanceProject.detect(folder: dir.path)
        #expect(project.engine == .webGeneric)
        #expect(project.usesFileBridge == false)

        try AssistanceInstaller.configure(project, options: .init(translation: false, cheats: true), running: false)
        let injected = try String(contentsOf: dir.appendingPathComponent("index.html"), encoding: .utf8)
        #expect(injected.contains("data-tsumigeya-assist"))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".tsumigeya-assist/cheats.js").path))

        try AssistanceInstaller.restore(project, running: false)
        let restored = try String(contentsOf: dir.appendingPathComponent("index.html"), encoding: .utf8)
        #expect(restored == html)
    }
}
