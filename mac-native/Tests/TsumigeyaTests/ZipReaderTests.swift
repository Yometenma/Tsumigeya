import Compression
import Foundation
import Testing
@testable import TsumigeyaCore

@Suite("ZipReader")
struct ZipReaderTests {

    @Test("往返解压 ZipWriter 写出的含中日文路径归档")
    func roundTripStoredEntries() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-zipreader-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let archive = root.appendingPathComponent("save.zip").path
        let dest = root.appendingPathComponent("out").path

        let payload = Array("存档内容-テスト-12345".utf8)
        let writeErr = ZipWriter.write(entries: [
            ZipWriter.Entry(path: "manifest.json", data: Array("{\"ok\":true}".utf8)),
            ZipWriter.Entry(path: "saves/日本語フォルダ/file1.rpgsave", data: payload),
        ], to: archive)
        #expect(writeErr == nil)

        let extractErr = ZipReader.extract(archive: archive, to: dest)
        #expect(extractErr == nil)

        let restored = try Data(contentsOf: URL(fileURLWithPath: dest).appendingPathComponent("saves/日本語フォルダ/file1.rpgsave"))
        #expect([UInt8](restored) == payload)
    }

    @Test("拒绝包含路径穿越的 ZIP 归档且不落盘")
    func rejectsPathTraversal() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-zipreader-evil-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let archive = root.appendingPathComponent("evil.zip").path
        let dest = root.appendingPathComponent("out").path

        let writeErr = ZipWriter.write(entries: [
            ZipWriter.Entry(path: "good.txt", data: Array("ok".utf8)),
            ZipWriter.Entry(path: "../escape.txt", data: Array("bad".utf8)),
        ], to: archive)
        #expect(writeErr == nil)

        let extractErr = ZipReader.extract(archive: archive, to: dest)
        #expect(extractErr != nil)
        #expect(!FileManager.default.fileExists(atPath: (dest as NSString).appendingPathComponent("good.txt")))
    }

    @Test("支持 Deflate 压缩条目解压并校验 CRC32")
    func extractsDeflateEntry() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-zipreader-deflate-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let raw = Array(String(repeating: "Tsumigeya iOS Save Data テスト 存档测试\n", count: 40).utf8)
        let crc = CRC32.compute(raw)
        var compressed = [UInt8](repeating: 0, count: raw.count + 256)
        let compLen = compressed.withUnsafeMutableBufferPointer { dst in
            raw.withUnsafeBufferPointer { src in
                compression_encode_buffer(
                    dst.baseAddress!, dst.count,
                    src.baseAddress!, src.count,
                    nil, COMPRESSION_ZLIB)
            }
        }
        #expect(compLen > 0)
        compressed = Array(compressed.prefix(compLen))

        let pathBytes = Array("saves/file1.rpgsave".utf8)
        var zip = Data()
        zip.append(contentsOf: [0x50, 0x4B, 0x03, 0x04])
        zip.append(contentsOf: ZipWriter.le16(20))
        zip.append(contentsOf: ZipWriter.le16(0x0800))
        zip.append(contentsOf: ZipWriter.le16(8))
        zip.append(contentsOf: ZipWriter.le16(0))
        zip.append(contentsOf: ZipWriter.le16(0))
        zip.append(contentsOf: ZipWriter.le32(crc))
        zip.append(contentsOf: ZipWriter.le32(UInt32(compressed.count)))
        zip.append(contentsOf: ZipWriter.le32(UInt32(raw.count)))
        zip.append(contentsOf: ZipWriter.le16(UInt16(pathBytes.count)))
        zip.append(contentsOf: ZipWriter.le16(0))
        zip.append(contentsOf: pathBytes)
        zip.append(contentsOf: compressed)

        let cdStart = UInt32(zip.count)
        zip.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])
        zip.append(contentsOf: ZipWriter.le16(20))
        zip.append(contentsOf: ZipWriter.le16(20))
        zip.append(contentsOf: ZipWriter.le16(0x0800))
        zip.append(contentsOf: ZipWriter.le16(8))
        zip.append(contentsOf: ZipWriter.le16(0))
        zip.append(contentsOf: ZipWriter.le16(0))
        zip.append(contentsOf: ZipWriter.le32(crc))
        zip.append(contentsOf: ZipWriter.le32(UInt32(compressed.count)))
        zip.append(contentsOf: ZipWriter.le32(UInt32(raw.count)))
        zip.append(contentsOf: ZipWriter.le16(UInt16(pathBytes.count)))
        zip.append(contentsOf: ZipWriter.le16(0))
        zip.append(contentsOf: ZipWriter.le16(0))
        zip.append(contentsOf: ZipWriter.le16(0))
        zip.append(contentsOf: ZipWriter.le16(0))
        zip.append(contentsOf: ZipWriter.le32(0))
        zip.append(contentsOf: ZipWriter.le32(0))
        zip.append(contentsOf: pathBytes)

        let cdSize = UInt32(zip.count) - cdStart
        zip.append(contentsOf: [0x50, 0x4B, 0x05, 0x06])
        zip.append(contentsOf: ZipWriter.le16(0))
        zip.append(contentsOf: ZipWriter.le16(0))
        zip.append(contentsOf: ZipWriter.le16(1))
        zip.append(contentsOf: ZipWriter.le16(1))
        zip.append(contentsOf: ZipWriter.le32(cdSize))
        zip.append(contentsOf: ZipWriter.le32(cdStart))
        zip.append(contentsOf: ZipWriter.le16(0))

        let archive = root.appendingPathComponent("deflate.zip").path
        let dest = root.appendingPathComponent("out").path
        try zip.write(to: URL(fileURLWithPath: archive))

        let err = ZipReader.extract(archive: archive, to: dest)
        #expect(err == nil)

        let restored = try Data(contentsOf: URL(fileURLWithPath: dest).appendingPathComponent("saves/file1.rpgsave"))
        #expect([UInt8](restored) == raw)
    }

    @Test("自动识别日文 CP932 编码（含 0x5C 尾字节与 Windows 扩展符）且不乱码")
    func extractsJapaneseCP932ZipWithoutMojibake() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-zipreader-cp932-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let cp932 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosJapanese.rawValue))
        )
        // 「表」「ソ」在 CP932 中第二字节为 0x5C（反斜杠），「①」为 Windows CP932 扩展字符
        let expectedPath = "ゲーム①/表示テスト/ソード.txt"
        let rawName = Array(expectedPath.data(using: cp932)!)
        let payload = Array("cp932-ok".utf8)
        let zip = Self.makeStoredZip(entries: [(nameBytes: rawName, extra: [], flags: 0, payload: payload)])

        let archive = root.appendingPathComponent("jp.zip").path
        let dest = root.appendingPathComponent("out").path
        try zip.write(to: URL(fileURLWithPath: archive))

        #expect(ZipReader.extract(archive: archive, to: dest) == nil)
        let restored = try Data(contentsOf: URL(fileURLWithPath: dest).appendingPathComponent(expectedPath))
        #expect([UInt8](restored) == payload)
    }

    @Test("自动识别中文 GB18030/GBK 编码 ZIP 文件名")
    func extractsChineseGBKZipWithoutMojibake() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-zipreader-gbk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let gbk = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        )
        let path1 = "汉化补丁/剧情文本/第一章.txt"
        let path2 = "汉化补丁/系统说明.txt"
        let payload = Array("gbk-ok".utf8)
        let zip = Self.makeStoredZip(entries: [
            (nameBytes: Array(path1.data(using: gbk)!), extra: [], flags: 0, payload: payload),
            (nameBytes: Array(path2.data(using: gbk)!), extra: [], flags: 0, payload: payload),
        ])

        let archive = root.appendingPathComponent("cn.zip").path
        let dest = root.appendingPathComponent("out").path
        try zip.write(to: URL(fileURLWithPath: archive))

        #expect(ZipReader.extract(archive: archive, to: dest) == nil)
        let restored = try Data(contentsOf: URL(fileURLWithPath: dest).appendingPathComponent(path1))
        #expect([UInt8](restored) == payload)
    }

    @Test("优先读取 Info-ZIP Unicode Path (0x7075) 扩展字段")
    func prefersInfoZipUnicodeExtraField() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-zipreader-upath-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let rawName = Array("fallback/file.txt".utf8)
        let unicodeName = "精确路径/日本語ファイル.txt"
        let unicodeBytes = Array(unicodeName.utf8)
        var extra: [UInt8] = []
        extra.append(contentsOf: ZipWriter.le16(0x7075))
        extra.append(contentsOf: ZipWriter.le16(UInt16(5 + unicodeBytes.count)))
        extra.append(1) // version
        extra.append(contentsOf: ZipWriter.le32(CRC32.compute(rawName)))
        extra.append(contentsOf: unicodeBytes)

        let payload = Array("upath-ok".utf8)
        let zip = Self.makeStoredZip(entries: [(nameBytes: rawName, extra: extra, flags: 0, payload: payload)])

        let archive = root.appendingPathComponent("upath.zip").path
        let dest = root.appendingPathComponent("out").path
        try zip.write(to: URL(fileURLWithPath: archive))

        #expect(ZipReader.extract(archive: archive, to: dest) == nil)
        let restored = try Data(contentsOf: URL(fileURLWithPath: dest).appendingPathComponent(unicodeName))
        #expect([UInt8](restored) == payload)
    }

    private static func makeStoredZip(
        entries: [(nameBytes: [UInt8], extra: [UInt8], flags: UInt16, payload: [UInt8])]
    ) -> Data {
        var zip = Data()
        var locals: [(offset: UInt32, crc: UInt32, entry: (nameBytes: [UInt8], extra: [UInt8], flags: UInt16, payload: [UInt8]))] = []
        for entry in entries {
            let offset = UInt32(zip.count)
            let crc = CRC32.compute(entry.payload)
            locals.append((offset, crc, entry))
            zip.append(contentsOf: [0x50, 0x4B, 0x03, 0x04])
            zip.append(contentsOf: ZipWriter.le16(20))
            zip.append(contentsOf: ZipWriter.le16(entry.flags))
            zip.append(contentsOf: ZipWriter.le16(0)) // stored
            zip.append(contentsOf: ZipWriter.le16(0))
            zip.append(contentsOf: ZipWriter.le16(0))
            zip.append(contentsOf: ZipWriter.le32(crc))
            zip.append(contentsOf: ZipWriter.le32(UInt32(entry.payload.count)))
            zip.append(contentsOf: ZipWriter.le32(UInt32(entry.payload.count)))
            zip.append(contentsOf: ZipWriter.le16(UInt16(entry.nameBytes.count)))
            zip.append(contentsOf: ZipWriter.le16(UInt16(entry.extra.count)))
            zip.append(contentsOf: entry.nameBytes)
            zip.append(contentsOf: entry.extra)
            zip.append(contentsOf: entry.payload)
        }
        let cdStart = UInt32(zip.count)
        for item in locals {
            let e = item.entry
            zip.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])
            zip.append(contentsOf: ZipWriter.le16(20))
            zip.append(contentsOf: ZipWriter.le16(20))
            zip.append(contentsOf: ZipWriter.le16(e.flags))
            zip.append(contentsOf: ZipWriter.le16(0))
            zip.append(contentsOf: ZipWriter.le16(0))
            zip.append(contentsOf: ZipWriter.le16(0))
            zip.append(contentsOf: ZipWriter.le32(item.crc))
            zip.append(contentsOf: ZipWriter.le32(UInt32(e.payload.count)))
            zip.append(contentsOf: ZipWriter.le32(UInt32(e.payload.count)))
            zip.append(contentsOf: ZipWriter.le16(UInt16(e.nameBytes.count)))
            zip.append(contentsOf: ZipWriter.le16(UInt16(e.extra.count)))
            zip.append(contentsOf: ZipWriter.le16(0))
            zip.append(contentsOf: ZipWriter.le16(0))
            zip.append(contentsOf: ZipWriter.le16(0))
            zip.append(contentsOf: ZipWriter.le32(0))
            zip.append(contentsOf: ZipWriter.le32(item.offset))
            zip.append(contentsOf: e.nameBytes)
            zip.append(contentsOf: e.extra)
        }
        let cdSize = UInt32(zip.count) - cdStart
        zip.append(contentsOf: [0x50, 0x4B, 0x05, 0x06])
        zip.append(contentsOf: ZipWriter.le16(0))
        zip.append(contentsOf: ZipWriter.le16(0))
        zip.append(contentsOf: ZipWriter.le16(UInt16(locals.count)))
        zip.append(contentsOf: ZipWriter.le16(UInt16(locals.count)))
        zip.append(contentsOf: ZipWriter.le32(cdSize))
        zip.append(contentsOf: ZipWriter.le32(cdStart))
        zip.append(contentsOf: ZipWriter.le16(0))
        return zip
    }
}
