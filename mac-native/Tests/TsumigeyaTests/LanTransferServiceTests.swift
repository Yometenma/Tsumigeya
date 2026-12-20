import Foundation
import Testing

@testable import TsumigeyaCore

@Suite("局域网互传服务")
struct LanTransferServiceTests {

    @Test("PIN 校验、作品清单查询、存档双向同步与游戏流式打包传输")
    func endToEndLanTransfer() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("tsmg-lan-test-\(UUID().uuidString)")
        let gameDir = root.appendingPathComponent("SampleRM")
        let saveDir = gameDir.appendingPathComponent("save")
        try fm.createDirectory(at: saveDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        try Data("<html><body>RM</body></html>".utf8).write(to: gameDir.appendingPathComponent("index.html"))
        try Data("{\"name\":\"sample\",\"main\":\"index.html\"}".utf8).write(to: gameDir.appendingPathComponent("package.json"))
        try Data("save-v1".utf8).write(to: saveDir.appendingPathComponent("file1.rpgsave"))

        let record = GameRecord(
            id: "1",
            gameTitle: "测试作品",
            gamePath: gameDir.appendingPathComponent("package.json").path,
            gameEngine: "nwjs"
        )
        let snapshot = LanTransferServer.GameSnapshot(record: record, dlsiteCode: "RJ01234567")

        let server = LanTransferServer(
            deviceName: "TestMac",
            platform: "macos",
            pin: "246810",
            gamesProvider: { [snapshot] }
        )
        let port = try await server.start(advertiseBonjour: false)
        defer { server.stop() }

        // 1. 错误 PIN 拒绝
        await #expect(throws: LanTransferError.self) {
            _ = try await LanTransferClient.fetchInfo(host: "127.0.0.1", port: port, pin: "000000")
        }

        // 2. 正确 PIN 获取清单
        let info = try await LanTransferClient.fetchInfo(host: "127.0.0.1", port: port, pin: "246810")
        #expect(info.deviceName == "TestMac")
        #expect(info.games.count == 1)
        #expect(info.games.first?.id == "1")
        #expect(info.games.first?.hasSaves == true)
        #expect(info.games.first?.iosCompatible == true)

        // 3. 拉取存档 ZIP 并修改后回传导入
        let pulledSaveZip = root.appendingPathComponent("pulled-save.zip")
        try await LanTransferClient.downloadSaveZip(
            host: "127.0.0.1", port: port, pin: "246810", gameID: "1", to: pulledSaveZip
        )
        #expect(fm.fileExists(atPath: pulledSaveZip.path))

        let importedCount = try await LanTransferClient.uploadSaveZip(
            host: "127.0.0.1", port: port, pin: "246810", gameID: "1", archiveURL: pulledSaveZip
        )
        #expect(importedCount == 1)

        // 4. 拉取流式打包的游戏 ZIP 并验证可正常解压
        let pulledGameZip = root.appendingPathComponent("pulled-game.zip")
        try await LanTransferClient.downloadGameZip(
            host: "127.0.0.1", port: port, pin: "246810", gameID: "1", to: pulledGameZip
        )
        let unpackedDir = root.appendingPathComponent("unpacked")
        try fm.createDirectory(at: unpackedDir, withIntermediateDirectories: true)
        let extractErr = ZipReader.extract(archive: pulledGameZip.path, to: unpackedDir.path)
        #expect(extractErr == nil)
        #expect(fm.fileExists(atPath: unpackedDir.appendingPathComponent("index.html").path))
        #expect(fm.fileExists(atPath: unpackedDir.appendingPathComponent("save/file1.rpgsave").path))
    }
}
