// 纯 Swift ZIP 读取与解压器（基于系统 Compression 框架，支持 Stored 与 Deflate）。
// 写盘前先全量校验条目路径安全，避免部分写入后才发现路径穿越。
import Compression
import Foundation

public enum ZipReader {

    public struct EntryInfo: Sendable, Equatable {
        public let path: String
        public let isDirectory: Bool
        public let method: UInt16
        public let crc32: UInt32
        public let compressedSize: UInt64
        public let uncompressedSize: UInt64
        public let localHeaderOffset: UInt64
    }

    public static func listEntries(archive: String) throws -> [EntryInfo] {
        let data = try Data(contentsOf: URL(fileURLWithPath: archive), options: .mappedIfSafe)
        return try parseCentralDirectory(data)
    }

    /// 安全解压 zip 到目标目录；成功返回 nil，失败返回错误文案。
    public static func extract(
        archive: String,
        to destination: String,
        fileManager: FileManager = .default
    ) -> String? {
        guard fileManager.fileExists(atPath: archive) else {
            return String(format: L10n.string("存档包不存在：%@"), "\(archive)")
        }

        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: archive), options: .mappedIfSafe)
        } catch {
            return String(format: L10n.string("读取失败：%@"), "\(error.localizedDescription)")
        }

        let entries: [EntryInfo]
        do {
            entries = try parseCentralDirectory(data)
        } catch let err as ExtractError {
            return err.message
        } catch {
            return String(format: L10n.string("解压失败：%@"), "\(error.localizedDescription)")
        }

        for entry in entries {
            do {
                try Extract.assertSafeEntry(entry.path)
            } catch let err as ExtractError {
                return err.message
            } catch {
                return error.localizedDescription
            }
        }

        let destURL = URL(fileURLWithPath: destination).standardizedFileURL
        if !fileManager.fileExists(atPath: destURL.path) {
            do {
                try fileManager.createDirectory(at: destURL, withIntermediateDirectories: true)
            } catch {
                return String(format: L10n.string("创建目标目录失败：%@"), "\(error.localizedDescription)")
            }
        }

        let resolvedDest = destURL.resolvingSymlinksInPath().path
        for entry in entries {
            let cleanRelative = entry.path.hasSuffix("/") ? String(entry.path.dropLast()) : entry.path
            if cleanRelative.isEmpty { continue }

            let targetURL = destURL.appendingPathComponent(cleanRelative).standardizedFileURL
            let resolvedParent = targetURL.deletingLastPathComponent().resolvingSymlinksInPath().path
            if resolvedParent != resolvedDest && !resolvedParent.hasPrefix(resolvedDest + "/") {
                return ExtractError.unsafeArchive(entry: entry.path).message
            }

            if entry.isDirectory {
                do {
                    try fileManager.createDirectory(at: targetURL, withIntermediateDirectories: true)
                } catch {
                    return String(format: L10n.string("创建目标目录失败：%@"), "\(error.localizedDescription)")
                }
                continue
            }

            do {
                try fileManager.createDirectory(
                    at: targetURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                let fileData = try extractPayload(entry, from: data)
                try fileData.write(to: targetURL, options: .atomic)
            } catch let err as ExtractError {
                return err.message
            } catch {
                return String(format: L10n.string("解压失败：%@"), "\(error.localizedDescription)")
            }
        }
        return nil
    }

    // MARK: - 解析

    private static func parseCentralDirectory(_ data: Data) throws -> [EntryInfo] {
        guard let eocdOffset = findEOCD(in: data) else {
            throw ExtractError.extractFailed(message: L10n.string("无效的 ZIP 归档（找不到中央目录结束标记）"))
        }

        let totalEntries16 = readUInt16(data, at: eocdOffset + 10)
        let cdSize32 = readUInt32(data, at: eocdOffset + 12)
        let cdOffset32 = readUInt32(data, at: eocdOffset + 16)

        var totalEntries = UInt64(totalEntries16)
        var cdOffset = UInt64(cdOffset32)
        var cdEnd = cdOffset + UInt64(cdSize32)

        if (totalEntries16 == 0xFFFF || cdSize32 == 0xFFFFFFFF || cdOffset32 == 0xFFFFFFFF),
           eocdOffset >= 20,
           readUInt32(data, at: eocdOffset - 20) == 0x07064B50 {
            let zip64EocdOffset = Int(readUInt64(data, at: eocdOffset - 12))
            if zip64EocdOffset >= 0, zip64EocdOffset + 56 <= data.count,
               readUInt32(data, at: zip64EocdOffset) == 0x06064B50 {
                totalEntries = readUInt64(data, at: zip64EocdOffset + 32)
                let cdSize64 = readUInt64(data, at: zip64EocdOffset + 40)
                cdOffset = readUInt64(data, at: zip64EocdOffset + 48)
                cdEnd = cdOffset + cdSize64
            }
        }

        guard cdOffset <= UInt64(data.count), cdEnd <= UInt64(data.count) else {
            throw ExtractError.extractFailed(message: L10n.string("ZIP 中央目录越界"))
        }

        var cursor = Int(cdOffset)
        var entries: [EntryInfo] = []
        entries.reserveCapacity(Int(min(totalEntries, 65536)))

        for _ in 0..<totalEntries {
            guard cursor + 46 <= Int(cdEnd), readUInt32(data, at: cursor) == 0x02014B50 else {
                throw ExtractError.extractFailed(message: L10n.string("ZIP 中央目录记录损坏"))
            }
            let versionMadeBy = readUInt16(data, at: cursor + 4)
            let flags = readUInt16(data, at: cursor + 8)
            let method = readUInt16(data, at: cursor + 10)
            let crc = readUInt32(data, at: cursor + 16)
            var compSize = UInt64(readUInt32(data, at: cursor + 20))
            var uncompSize = UInt64(readUInt32(data, at: cursor + 24))
            let nameLen = Int(readUInt16(data, at: cursor + 28))
            let extraLen = Int(readUInt16(data, at: cursor + 30))
            let commentLen = Int(readUInt16(data, at: cursor + 32))
            let externalAttrs = readUInt32(data, at: cursor + 38)
            var localOffset = UInt64(readUInt32(data, at: cursor + 42))

            let nameStart = cursor + 46
            let extraStart = nameStart + nameLen
            let nextCursor = extraStart + extraLen + commentLen
            guard nextCursor <= Int(cdEnd) else {
                throw ExtractError.extractFailed(message: L10n.string("ZIP 条目越界"))
            }

            let nameData = data.subdata(in: nameStart..<extraStart)
            let name = decodeFileName(nameData, utf8Flag: (flags & 0x0800) != 0)

            // 拒绝 UNIX 符号链接条目，防止软链逃逸。
            let isUnix = (versionMadeBy >> 8) == 3
            let unixMode = (externalAttrs >> 16) & 0o170000
            if isUnix && unixMode == 0o120000 {
                throw ExtractError.unsafeArchive(entry: name)
            }

            if compSize == 0xFFFFFFFF || uncompSize == 0xFFFFFFFF || localOffset == 0xFFFFFFFF {
                parseZip64Extra(
                    data, start: extraStart, length: extraLen,
                    uncompSize: &uncompSize, compSize: &compSize, localOffset: &localOffset)
            }

            let isDir = name.hasSuffix("/") || (isUnix && unixMode == 0o040000)
            entries.append(EntryInfo(
                path: name,
                isDirectory: isDir,
                method: method,
                crc32: crc,
                compressedSize: compSize,
                uncompressedSize: uncompSize,
                localHeaderOffset: localOffset))
            cursor = nextCursor
        }
        return entries
    }

    private static func extractPayload(_ entry: EntryInfo, from data: Data) throws -> Data {
        let localOffset = Int(entry.localHeaderOffset)
        guard localOffset + 30 <= data.count, readUInt32(data, at: localOffset) == 0x04034B50 else {
            throw ExtractError.extractFailed(message: L10n.string("ZIP 本地文件头损坏"))
        }
        let localNameLen = Int(readUInt16(data, at: localOffset + 26))
        let localExtraLen = Int(readUInt16(data, at: localOffset + 28))
        let payloadStart = localOffset + 30 + localNameLen + localExtraLen
        let payloadEnd = payloadStart + Int(entry.compressedSize)
        guard payloadStart <= payloadEnd, payloadEnd <= data.count else {
            throw ExtractError.extractFailed(message: L10n.string("ZIP 文件数据越界"))
        }

        let output: Data
        switch entry.method {
        case 0:
            output = data.subdata(in: payloadStart..<payloadEnd)
        case 8:
            output = try inflateRaw(
                data,
                range: payloadStart..<payloadEnd,
                expectedSize: Int(entry.uncompressedSize))
        default:
            throw ExtractError.extractFailed(
                message: String(format: L10n.string("不支持的 ZIP 压缩方式：%@"), "\(entry.method)"))
        }

        let actualCRC = CRC32.compute([UInt8](output))
        guard actualCRC == entry.crc32 else {
            throw ExtractError.extractFailed(
                message: String(format: L10n.string("ZIP 校验和不一致：%@"), entry.path))
        }
        return output
    }

    private static func inflateRaw(_ data: Data, range: Range<Int>, expectedSize: Int) throws -> Data {
        if expectedSize == 0 { return Data() }
        let compressedCount = range.count
        var destination = Data(count: expectedSize)

        let decodedSize: Int = destination.withUnsafeMutableBytes { dstBuf in
            data.withUnsafeBytes { srcBuf in
                guard let dstPtr = dstBuf.bindMemory(to: UInt8.self).baseAddress,
                      let srcBase = srcBuf.bindMemory(to: UInt8.self).baseAddress else {
                    return 0
                }
                return compression_decode_buffer(
                    dstPtr, expectedSize,
                    srcBase.advanced(by: range.lowerBound), compressedCount,
                    nil, COMPRESSION_ZLIB)
            }
        }
        guard decodedSize == expectedSize else {
            throw ExtractError.extractFailed(message: L10n.string("Deflate 解压失败"))
        }
        return destination
    }

    // MARK: - 工具

    private static func findEOCD(in data: Data) -> Int? {
        guard data.count >= 22 else { return nil }
        let minOffset = max(0, data.count - 65557)
        var pos = data.count - 22
        while pos >= minOffset {
            if readUInt32(data, at: pos) == 0x06054B50 {
                let commentLen = Int(readUInt16(data, at: pos + 20))
                if pos + 22 + commentLen == data.count {
                    return pos
                }
            }
            if pos == 0 { break }
            pos -= 1
        }
        return nil
    }

    private static func parseZip64Extra(
        _ data: Data, start: Int, length: Int,
        uncompSize: inout UInt64, compSize: inout UInt64, localOffset: inout UInt64
    ) {
        var pos = start
        let end = start + length
        while pos + 4 <= end {
            let headerID = readUInt16(data, at: pos)
            let fieldSize = Int(readUInt16(data, at: pos + 2))
            pos += 4
            guard pos + fieldSize <= end else { break }
            if headerID == 0x0001 {
                var fieldPos = pos
                if uncompSize == 0xFFFFFFFF, fieldPos + 8 <= pos + fieldSize {
                    uncompSize = readUInt64(data, at: fieldPos); fieldPos += 8
                }
                if compSize == 0xFFFFFFFF, fieldPos + 8 <= pos + fieldSize {
                    compSize = readUInt64(data, at: fieldPos); fieldPos += 8
                }
                if localOffset == 0xFFFFFFFF, fieldPos + 8 <= pos + fieldSize {
                    localOffset = readUInt64(data, at: fieldPos)
                }
                return
            }
            pos += fieldSize
        }
    }

    private static func decodeFileName(_ data: Data, utf8Flag: Bool) -> String {
        if utf8Flag, let s = String(data: data, encoding: .utf8) { return s }
        if let s = String(data: data, encoding: .utf8) { return s }
        if let s = String(data: data, encoding: .shiftJIS) { return s }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    private static func readUInt16(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func readUInt64(_ data: Data, at offset: Int) -> UInt64 {
        UInt64(readUInt32(data, at: offset))
            | (UInt64(readUInt32(data, at: offset + 4)) << 32)
    }
}
