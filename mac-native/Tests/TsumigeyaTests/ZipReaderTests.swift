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
}
