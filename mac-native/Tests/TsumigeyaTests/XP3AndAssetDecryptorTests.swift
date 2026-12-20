import Foundation
import Testing

@testable import TsumigeyaCore

@Suite("XP3 归档与 RPG Maker 加密资源只读解析")
struct XP3AndAssetDecryptorTests {

    @Test("XP3 归档支持存储与 zlib 压缩条目及日文 UTF-16LE 路径往返读取")
    func xp3PackAndInspectRoundTrip() throws {
        let script1 = Data("[cm]こんにちは世界\n".utf8)
        let script2 = Data(repeating: 0x41, count: 4096)
        let archiveData = try XP3Archive.pack(files: [
            ("scenario/プロローグ.ks", script1, false),
            ("system/init.tjs", script2, true),
        ])

        let archive = try XP3Archive.inspect(archiveData)
        #expect(archive.entries.count == 2)
        #expect(try archive.readFile(named: "scenario/プロローグ.ks", from: archiveData) == script1)
        #expect(try archive.readFile(named: "SYSTEM/INIT.TJS", from: archiveData) == script2)
    }

    @Test("XP3 拒绝路径穿越条目")
    func xp3RejectsUnsafePath() {
        #expect(throws: XP3Error.self) {
            _ = try XP3Archive.pack(files: [("../evil.ks", Data("x".utf8), false)])
        }
    }

    @Test("RPGMakerAssetDecryptor 支持无密钥还原 PNG 与有密钥还原任意资源")
    func rpgMakerDecryptRoundTrip() throws {
        let keyHex = "0123456789abcdef0123456789abcdef"

        // 构造模拟 PNG（16 字节标准头 + 后续像素载荷）
        var fakePNG = Data(RPGMakerAssetDecryptor.pngHeader)
        fakePNG.append(Data("PNG_BODY_PAYLOAD_1234567890".utf8))

        let encryptedPNG = try #require(RPGMakerAssetDecryptor.encrypt(fakePNG, encryptionKeyHex: keyHex))
        #expect(RPGMakerAssetDecryptor.isEncryptedAsset(encryptedPNG))
        // 无密钥直接还原 PNG
        #expect(RPGMakerAssetDecryptor.decryptPNG(encryptedPNG) == fakePNG)
        // 有密钥同样还原一致
        #expect(RPGMakerAssetDecryptor.decrypt(encryptedPNG, encryptionKeyHex: keyHex) == fakePNG)

        // 模拟 OGG 音频资源用密钥还原
        let fakeOgg = Data("OggS\u{00}\u{02}audio-data-0123456789".utf8)
        let encryptedOgg = try #require(RPGMakerAssetDecryptor.encrypt(fakeOgg, encryptionKeyHex: keyHex))
        #expect(RPGMakerAssetDecryptor.decrypt(encryptedOgg, encryptionKeyHex: keyHex) == fakeOgg)

        // System.json 密钥读取与图片枚举
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("tsmg-rm-dec-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir.appendingPathComponent("www/data"), withIntermediateDirectories: true)
        try fm.createDirectory(at: dir.appendingPathComponent("www/img/pictures"), withIntermediateDirectories: true)
        try Data("{\"encryptionKey\":\"\(keyHex)\"}".utf8).write(to: dir.appendingPathComponent("www/data/System.json"))
        try encryptedPNG.write(to: dir.appendingPathComponent("www/img/pictures/cg01.rpgmvp"))

        #expect(RPGMakerAssetDecryptor.readEncryptionKey(in: dir) == keyHex)
        let images = RPGMakerAssetDecryptor.listEncryptedImages(in: dir)
        #expect(images.count == 1)
        #expect(images.first?.lastPathComponent == "cg01.rpgmvp")
    }
}
