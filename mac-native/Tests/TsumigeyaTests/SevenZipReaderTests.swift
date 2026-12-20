import Foundation
import Testing

@testable import TsumigeyaCore

@Suite("SWCompression 7z 安全解压")
struct SevenZipReaderTests {

    @Test("不存在的 .7z 文件返回明确错误")
    func missingArchiveReturnsError() {
        let err = SevenZipReader.extract(archive: "/nonexistent/sample.7z", to: "/tmp/tsmg-7z-none")
        #expect(err != nil)
    }

    @Test("损坏或非 .7z 数据被拒绝且不建目标目录")
    func invalidArchiveRejectedWithoutCreatingDestination() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("tsmg-7z-bad-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let badFile = root.appendingPathComponent("corrupt.7z")
        let dst = root.appendingPathComponent("out")
        try Data("not-a-7z-archive".utf8).write(to: badFile)

        let err = SevenZipReader.extract(archive: badFile.path, to: dst.path)
        #expect(err != nil)
        #expect(!fm.fileExists(atPath: dst.path))
    }
}
