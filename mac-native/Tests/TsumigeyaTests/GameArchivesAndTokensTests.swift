import Foundation
import Testing
@testable import TsumigeyaCore

@Suite("GameArchivesAndTokens")
struct GameArchivesAndTokensTests {

    // MARK: - ASAR

    @Test("ASAR 打包、解析、读取与安全解包往返")
    func asarRoundTripAndExtract() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-asar-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let ksText = "*start\nこんにちは[p]\nテスト台詞\n"
        let asarData = try AsarArchive.pack(files: [
            ("tyrano/plugins/kag/kag.js", Data("console.log('kag');".utf8)),
            ("data/scenario/first.ks", Data(ksText.utf8)),
            ("data/日本語/readme.txt", Data("内容".utf8)),
        ])

        let archive = try AsarArchive.inspect(asarData)
        #expect(archive.isTyranoArchive)
        #expect(try archive.readFile("data/scenario/first.ks", from: asarData) == Data(ksText.utf8))

        let asarURL = root.appendingPathComponent("resources/app.asar")
        try FileManager.default.createDirectory(at: asarURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try asarData.write(to: asarURL)

        #expect(AsarArchive.locateAppAsar(in: root)?.path == asarURL.path)

        let outDir = root.appendingPathComponent("unpacked")
        let count = try AsarArchive.extract(archive: asarURL, to: outDir)
        #expect(count == 3)
        let extracted = try String(contentsOf: outDir.appendingPathComponent("data/scenario/first.ks"), encoding: .utf8)
        #expect(extracted == ksText)

        let project = AssistanceProject(
            root: root,
            page: root.appendingPathComponent("index.html"),
            content: root,
            edition: "TyranoScript",
            identity: "test-tyrano-asar",
            engine: .tyrano
        )
        let entries = try TyranoAssistanceModule.extractFromAsar(project, asarURL: asarURL)
        #expect(entries.map(\.source) == ["こんにちは", "テスト台詞"])
    }

    @Test("ASAR 拒绝路径穿越与损坏头部")
    func asarRejectsUnsafeAndCorrupt() throws {
        #expect(throws: AsarError.self) {
            _ = try AsarArchive.inspect(Data([0, 1, 2]))
        }

        // 手工构造包含 `..` 键名的恶意 ASAR 头
        let evilJSON = Data("{\"files\":{\"..\":{\"files\":{\"evil.txt\":{\"size\":1,\"offset\":\"0\"}}}}}".utf8)
        let aligned = (evilJSON.count + 3) & ~3
        let innerPayload = UInt32(4 + aligned)
        let headerSize = UInt32(4 + Int(innerPayload))
        var raw = Data()
        for v in [UInt32(4), headerSize, innerPayload, UInt32(evilJSON.count)] {
            raw.append(UInt8(v & 0xFF))
            raw.append(UInt8((v >> 8) & 0xFF))
            raw.append(UInt8((v >> 16) & 0xFF))
            raw.append(UInt8((v >> 24) & 0xFF))
        }
        raw.append(evilJSON)
        raw.append(Data(repeating: 0, count: aligned - evilJSON.count))
        raw.append(Data("x".utf8))

        #expect(throws: AsarError.self) {
            _ = try AsarArchive.inspect(raw)
        }
    }

    // MARK: - Ren'Py RPA

    @Test("RPA-3.0 解析与 Ren'Py 剧本提取")
    func rpaRoundTripAndExtract() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-rpa-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let gameDir = root.appendingPathComponent("game")
        try FileManager.default.createDirectory(at: gameDir, withIntermediateDirectories: true)

        let script = """
        label start:
            e "おはよう、世界！"
            "次の行です。"
        """
        let rpaData = try RenPyArchive.packRPA3(files: [
            ("script.rpy", Data(script.utf8)),
            ("notes.txt", Data("hello".utf8)),
        ], key: 0x1A2B_3C4D)

        let archive = try RenPyArchive.inspect(rpaData)
        #expect(archive.version == "RPA-3.0")
        #expect(archive.entries.count == 2)
        #expect(try archive.readFile("script.rpy", from: rpaData) == Data(script.utf8))

        let rpaURL = gameDir.appendingPathComponent("archive.rpa")
        try rpaData.write(to: rpaURL)

        let project = AssistanceProject(
            root: root,
            page: gameDir.appendingPathComponent("zz_tsumigeya_assist.rpy"),
            content: gameDir,
            edition: "Ren’Py",
            identity: "test-renpy-rpa",
            engine: .renpy
        )
        let entries = try RenPyAssistanceModule.extractFromRPAArchives(project)
        #expect(entries.map(\.source) == ["おはよう、世界！", "次の行です。"])
    }

    @Test("RPA 拒绝危险 Pickle 操作码（GLOBAL）")
    func rpaRejectsDangerousPickleOpcode() throws {
        // 构造含 GLOBAL(0x63) 操作码的伪造索引
        let evilPickle = Data([0x80, 0x02, 0x63, 0x6F, 0x73, 0x0A, 0x73, 0x79, 0x73, 0x74, 0x65, 0x6D, 0x0A, 0x2E])
        let compressed = try RenPyArchive.compressZlib(evilPickle)
        let header = String(format: "RPA-2.0 %016llx\n", UInt64(25))
        var raw = Data(header.utf8)
        raw.append(compressed)

        #expect(throws: RenPyArchiveError.self) {
            _ = try RenPyArchive.inspect(raw)
        }
    }

    // MARK: - RGSS

    @Test("RGSS v1 (.rgssad) 与 v3 (.rgss3a) 加密归档往返解密")
    func rgssV1AndV3RoundTrip() throws {
        let payloadA = Data("0123456789ABCDEF-こんにちは世界-长文本验证密钥滚动".utf8)
        let payloadB = Data("second file payload!".utf8)

        let v1Data = try RGSSArchive.pack(version: 1, files: [
            ("Data/Map001.rxdata", payloadA),
            ("Data/System.rxdata", payloadB),
        ])
        let v1 = try RGSSArchive.inspect(v1Data)
        #expect(v1.version == 1)
        #expect(v1.entries.count == 2)
        #expect(try v1.readFile("Data/Map001.rxdata", from: v1Data) == payloadA)
        #expect(try v1.readFile("data/system.rxdata", from: v1Data) == payloadB)

        let v3Data = try RGSSArchive.pack(version: 3, files: [
            ("Data/Map001.rvdata2", payloadA),
            ("Data/Actors.rvdata2", payloadB),
        ], seed: 0x00AB_CDEF)
        let v3 = try RGSSArchive.inspect(v3Data)
        #expect(v3.version == 3)
        #expect(v3.entries.count == 2)
        #expect(try v3.readFile("Data/Map001.rvdata2", from: v3Data) == payloadA)
        #expect(try v3.readFile("Data/Actors.rvdata2", from: v3Data) == payloadB)
    }

    @Test("RGSS 拒绝非法头部与未知版本")
    func rgssRejectsInvalidHeader() {
        #expect(throws: RGSSArchiveError.self) {
            _ = try RGSSArchive.inspect(Data("NOTRGSS\0".utf8))
        }
        #expect(throws: RGSSArchiveError.self) {
            _ = try RGSSArchive.inspect(Data("RGSSAD\0\u{02}".utf8))
        }
    }

    // MARK: - TranslationTokens

    @Test("TranslationTokens 支持扩展控制符、容错还原与免翻译判定")
    func translationTokensEnhancedGuard() throws {
        let source = ##"\C[1]%(hero)s\#[2] #FFAA00 获得了 100%% 经验！"##
        let (protected, tokens) = TranslationTokens.protect(source)
        #expect(tokens == [#"\C[1]"#, "%(hero)s", ##"\#[2]"##, "#FFAA00", "%%"])
        #expect(protected.contains("⟦TSMG_0⟧"))

        // 模拟大模型把括号改成方括号/全角括号并夹带空格
        let llmOutput = "[TSMG_0] 【 TSMG_1 】 ⟦ tsmg_2 ⟧ [TSMG_3] 获得了 100⟦TSMG_4⟧ 经验！"
        let restored = try TranslationTokens.restore(llmOutput, tokens: tokens)
        #expect(restored == ##"\C[1] %(hero)s \#[2] #FFAA00 获得了 100%% 经验！"##)
        try TranslationTokens.validate(source: source, target: restored)

        // 批内带行号占位符容错还原
        let batchRestored = try TranslationTokens.restoreBatchItem(
            "【TSMG_3_0】你好 [TSMG_3_1]",
            line: 3,
            tokens: [#"\C[2]"#, #"\."#]
        )
        #expect(batchRestored == #"\C[2]你好 \."#)

        // 未知占位符必须拒绝
        #expect(throws: AssistanceError.self) {
            _ = try TranslationTokens.restore("你好 [TSMG_9]", tokens: [])
        }

        // 纯符号 / 纯控制符免翻译判定
        #expect(TranslationTokens.shouldSkipTranslation("……"))
        #expect(TranslationTokens.shouldSkipTranslation(#"\C[1]100\C[0]"#))
        #expect(TranslationTokens.shouldSkipTranslation("!? --- 123"))
        #expect(!TranslationTokens.shouldSkipTranslation(#"\C[1]こんにちは\C[0]"#))
        #expect(!TranslationTokens.shouldSkipTranslation("HP +10"))
    }
}
