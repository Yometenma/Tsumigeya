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
        struct RawEntry {
            let nameData: Data
            let extraStart: Int
            let extraLen: Int
            let versionMadeBy: UInt16
            let flags: UInt16
            let method: UInt16
            let crc: UInt32
            let compSize: UInt64
            let uncompSize: UInt64
            let externalAttrs: UInt32
            let localOffset: UInt64
        }
        var rawEntries: [RawEntry] = []
        rawEntries.reserveCapacity(Int(min(totalEntries, 65536)))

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

            if compSize == 0xFFFFFFFF || uncompSize == 0xFFFFFFFF || localOffset == 0xFFFFFFFF {
                parseZip64Extra(
                    data, start: extraStart, length: extraLen,
                    uncompSize: &uncompSize, compSize: &compSize, localOffset: &localOffset)
            }

            rawEntries.append(RawEntry(
                nameData: data.subdata(in: nameStart..<extraStart),
                extraStart: extraStart,
                extraLen: extraLen,
                versionMadeBy: versionMadeBy,
                flags: flags,
                method: method,
                crc: crc,
                compSize: compSize,
                uncompSize: uncompSize,
                externalAttrs: externalAttrs,
                localOffset: localOffset
            ))
            cursor = nextCursor
        }

        // 整包投票决定非 UTF-8 标志条目的默认编码（CP932 / GB18030 / UTF-8），避免单文件孤立误判。
        let nonUTF8Names = rawEntries
            .filter { ($0.flags & 0x0800) == 0 }
            .map(\.nameData)
        let preferredLegacyEncoding = detectArchiveLegacyEncoding(nonUTF8Names)

        var entries: [EntryInfo] = []
        entries.reserveCapacity(rawEntries.count)
        for raw in rawEntries {
            let unicodeExtra = parseInfoZipUnicodePath(
                data,
                start: raw.extraStart,
                length: raw.extraLen,
                rawNameData: raw.nameData
            )
            let decodedName = unicodeExtra ?? decodeFileName(
                raw.nameData,
                utf8Flag: (raw.flags & 0x0800) != 0,
                legacyEncoding: preferredLegacyEncoding
            )
            // 多字节解码完成后再把 Windows 路径分隔符 `\` 归一化为 `/`，避免破坏 CP932/GBK 第二字节含 0x5C 的汉字（如「表」「ソ」）。
            let name = decodedName.replacingOccurrences(of: "\\", with: "/")

            // 拒绝 UNIX 符号链接条目，防止软链逃逸。
            let isUnix = (raw.versionMadeBy >> 8) == 3
            let unixMode = (raw.externalAttrs >> 16) & 0o170000
            if isUnix && unixMode == 0o120000 {
                throw ExtractError.unsafeArchive(entry: name)
            }

            let isDir = name.hasSuffix("/") || (isUnix && unixMode == 0o040000)
            entries.append(EntryInfo(
                path: name,
                isDirectory: isDir,
                method: raw.method,
                crc32: raw.crc,
                compressedSize: raw.compSize,
                uncompressedSize: raw.uncompSize,
                localHeaderOffset: raw.localOffset))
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

    private static let cp932Encoding = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosJapanese.rawValue))
    )
    private static let gb18030Encoding = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
    )

    /// 解析 Info-ZIP Unicode Path Extra Field (`0x7075`)，校验原名字节 CRC32 一致后返回精确 UTF-8 路径。
    private static func parseInfoZipUnicodePath(
        _ data: Data,
        start: Int,
        length: Int,
        rawNameData: Data
    ) -> String? {
        var pos = start
        let end = start + length
        while pos + 4 <= end {
            let headerID = readUInt16(data, at: pos)
            let fieldSize = Int(readUInt16(data, at: pos + 2))
            pos += 4
            guard pos + fieldSize <= end else { break }
            if headerID == 0x7075, fieldSize >= 5 {
                let version = data[pos]
                let nameCRC = readUInt32(data, at: pos + 1)
                if version == 1, nameCRC == CRC32.compute([UInt8](rawNameData)) {
                    let utf8Data = data.subdata(in: (pos + 5)..<(pos + fieldSize))
                    if let decoded = String(data: utf8Data, encoding: .utf8), !decoded.isEmpty {
                        return decoded
                    }
                }
            }
            pos += fieldSize
        }
        return nil
    }

    /// 整包投票探测无 UTF-8 标志的遗留文件名编码：优先识别合法 UTF-8，否则在 CP932（日文）与 GB18030（中文）间择优。
    static func detectArchiveLegacyEncoding(_ nameBuffers: [Data]) -> String.Encoding {
        let nonASCII = nameBuffers.filter { buf in buf.contains(where: { $0 >= 0x80 }) }
        guard !nonASCII.isEmpty else { return .utf8 }

        if nonASCII.allSatisfy({ String(data: $0, encoding: .utf8) != nil }) {
            return .utf8
        }

        let cp932Score = scoreEncoding(cp932Encoding, on: nonASCII, preferJapanese: true)
        let gbScore = scoreEncoding(gb18030Encoding, on: nonASCII, preferJapanese: false)

        if cp932Score > 0 || gbScore > 0 {
            return cp932Score >= gbScore ? cp932Encoding : gb18030Encoding
        }
        return cp932Encoding
    }

    private static func scoreEncoding(_ encoding: String.Encoding, on buffers: [Data], preferJapanese: Bool) -> Int {
        var score = 0
        for buf in buffers {
            guard let decoded = String(data: buf, encoding: encoding) else {
                score -= 20
                continue
            }
            score += 4
            for scalar in decoded.unicodeScalars {
                let v = scalar.value
                if (0x3040...0x30FF).contains(v) {
                    // 平假名 / 片假名强烈指向日文 CP932
                    score += preferJapanese ? 8 : -2
                } else if (0x4E00...0x9FFF).contains(v) {
                    score += 3
                } else if (0xFF61...0xFF9F).contains(v) {
                    // 半角片假名在中文 GBK 误解为 CP932 时极常出现，扣分防误判
                    score -= 3
                } else if v == 0xFFFD || v < 0x20 {
                    score -= 10
                }
            }
        }
        return score
    }

    static func decodeFileName(_ data: Data, utf8Flag: Bool, legacyEncoding: String.Encoding = cp932Encoding) -> String {
        if utf8Flag, let s = String(data: data, encoding: .utf8) { return s }
        if legacyEncoding == .utf8, let s = String(data: data, encoding: .utf8) { return s }
        if let s = String(data: data, encoding: legacyEncoding) { return s }
        if let s = String(data: data, encoding: .utf8) { return s }
        if let s = String(data: data, encoding: cp932Encoding) { return s }
        if let s = String(data: data, encoding: gb18030Encoding) { return s }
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
