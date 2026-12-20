// 纯 Swift KiriKiri XP3 只读归档解析器（兼容 macOS / iOS，参考 GARbro 公开格式规范）。
// 支持标准未加密及 zlib 压缩索引/分段的 XP3 v1/v2 归档读取，供静态台词提取与只读检查使用。
import Foundation
import zlib

public enum XP3Error: Error, LocalizedError, Sendable, Equatable {
    case invalidHeader(String)
    case encryptedEntry(String)
    case unsafePath(String)
    case entryNotFound(String)
    case limitExceeded(String)
    case decompressionFailed(String)
    case ioFailed(String)

    public var message: String {
        switch self {
        case .invalidHeader(let detail):
            return String(format: L10n.string("无效的 XP3 归档：%@"), detail)
        case .encryptedEntry(let path):
            return String(format: L10n.string("XP3 条目已加密，无法直接读取：%@"), path)
        case .unsafePath(let path):
            return String(format: L10n.string("XP3 归档包含不安全路径：%@"), path)
        case .entryNotFound(let path):
            return String(format: L10n.string("XP3 归档中找不到文件：%@"), path)
        case .limitExceeded(let detail):
            return String(format: L10n.string("XP3 归档超出安全限制：%@"), detail)
        case .decompressionFailed(let detail):
            return String(format: L10n.string("XP3 解压失败：%@"), detail)
        case .ioFailed(let detail):
            return String(format: L10n.string("XP3 读取失败：%@"), detail)
        }
    }

    public var errorDescription: String? { message }
}

public struct XP3Segment: Sendable, Equatable {
    public let isCompressed: Bool
    public let offset: Int
    public let originalSize: Int
    public let packedSize: Int

    public init(isCompressed: Bool, offset: Int, originalSize: Int, packedSize: Int) {
        self.isCompressed = isCompressed
        self.offset = offset
        self.originalSize = originalSize
        self.packedSize = packedSize
    }
}

public struct XP3Entry: Sendable, Equatable {
    public let path: String
    public let originalSize: Int
    public let isEncrypted: Bool
    public let segments: [XP3Segment]

    public init(path: String, originalSize: Int, isEncrypted: Bool, segments: [XP3Segment]) {
        self.path = path
        self.originalSize = originalSize
        self.isEncrypted = isEncrypted
        self.segments = segments
    }
}

public struct XP3Archive: Sendable, Equatable {
    public static let magic: [UInt8] = [0x58, 0x50, 0x33, 0x0D, 0x0A, 0x20, 0x0A, 0x1A, 0x8B, 0x67, 0x01]
    public static let maxIndexBytes = 64 * 1024 * 1024
    public static let maxEntryCount = 100_000
    public static let maxSingleFileBytes = 256 * 1024 * 1024

    public let entries: [XP3Entry]
    private let indexByPath: [String: XP3Entry]

    public init(entries: [XP3Entry]) {
        self.entries = entries
        var map: [String: XP3Entry] = [:]
        map.reserveCapacity(entries.count)
        for entry in entries {
            map[entry.path.lowercased()] = entry
        }
        self.indexByPath = map
    }

    public func entry(for path: String) -> XP3Entry? {
        let normalized = path.replacingOccurrences(of: "\\", with: "/").lowercased()
        return indexByPath[normalized]
    }

    public static func inspect(at url: URL) throws -> XP3Archive {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw XP3Error.ioFailed(error.localizedDescription)
        }
        return try inspect(data)
    }

    public static func inspect(_ data: Data) throws -> XP3Archive {
        guard data.count >= 19, Array(data.prefix(11)) == magic else {
            throw XP3Error.invalidHeader("魔数不匹配")
        }

        var indexOffset = Int(readUInt64LE(data, at: 11))
        // XP3 v2 扩展头（offset == 0x17 且后续为版本标记）
        if indexOffset == 0x17, data.count >= 32 {
            let minorVersion = readUInt32LE(data, at: 19)
            if minorVersion == 1 {
                indexOffset = Int(readUInt64LE(data, at: 24))
            }
        }
        guard indexOffset >= 19, indexOffset + 9 <= data.count else {
            throw XP3Error.invalidHeader("索引偏移越界")
        }

        let indexFlags = data[indexOffset]
        let isCompressed = (indexFlags & 0x01) != 0
        let indexData: Data
        if isCompressed {
            guard indexOffset + 17 <= data.count else {
                throw XP3Error.invalidHeader("压缩索引头截断")
            }
            let packedSize = Int(readUInt64LE(data, at: indexOffset + 1))
            let unpackedSize = Int(readUInt64LE(data, at: indexOffset + 9))
            guard packedSize >= 0, unpackedSize > 0, unpackedSize <= maxIndexBytes,
                  indexOffset + 17 + packedSize <= data.count else {
                throw XP3Error.limitExceeded("索引大小异常")
            }
            let compressed = data.subdata(in: (indexOffset + 17)..<(indexOffset + 17 + packedSize))
            indexData = try zlibDecompress(compressed, expectedSize: unpackedSize)
        } else {
            let rawSize = Int(readUInt64LE(data, at: indexOffset + 1))
            guard rawSize >= 0, rawSize <= maxIndexBytes,
                  indexOffset + 9 + rawSize <= data.count else {
                throw XP3Error.limitExceeded("索引大小异常")
            }
            indexData = data.subdata(in: (indexOffset + 9)..<(indexOffset + 9 + rawSize))
        }

        var entries: [XP3Entry] = []
        var cursor = 0
        while cursor + 12 <= indexData.count {
            let tag = String(decoding: indexData[cursor..<(cursor + 4)], as: UTF8.self)
            let chunkSize = Int(readUInt64LE(indexData, at: cursor + 4))
            let chunkStart = cursor + 12
            let chunkEnd = chunkStart + chunkSize
            guard chunkSize >= 0, chunkEnd <= indexData.count else {
                throw XP3Error.invalidHeader("File 块越界")
            }
            cursor = chunkEnd

            guard tag == "File" else { continue }
            guard entries.count < maxEntryCount else {
                throw XP3Error.limitExceeded("条目数量超限")
            }
            if let entry = try parseFileChunk(indexData.subdata(in: chunkStart..<chunkEnd), totalArchiveSize: data.count) {
                entries.append(entry)
            }
        }
        return XP3Archive(entries: entries)
    }

    public func readEntry(_ entry: XP3Entry, from archiveData: Data) throws -> Data {
        guard !entry.isEncrypted else {
            throw XP3Error.encryptedEntry(entry.path)
        }
        guard entry.originalSize >= 0, entry.originalSize <= Self.maxSingleFileBytes else {
            throw XP3Error.limitExceeded(entry.path)
        }
        var output = Data()
        output.reserveCapacity(entry.originalSize)
        for seg in entry.segments {
            guard seg.offset >= 0, seg.packedSize >= 0,
                  seg.offset + seg.packedSize <= archiveData.count else {
                throw XP3Error.invalidHeader("分段越界：\(entry.path)")
            }
            let slice = archiveData.subdata(in: seg.offset..<(seg.offset + seg.packedSize))
            if seg.isCompressed {
                let inflated = try Self.zlibDecompress(slice, expectedSize: seg.originalSize)
                output.append(inflated)
            } else {
                output.append(slice)
            }
        }
        return output
    }

    public func readFile(named path: String, from archiveData: Data) throws -> Data {
        guard let entry = entry(for: path) else {
            throw XP3Error.entryNotFound(path)
        }
        return try readEntry(entry, from: archiveData)
    }

    /// 构造标准未加密 XP3 归档（供单元测试与工具复用）。
    public static func pack(files: [(path: String, data: Data, compress: Bool)]) throws -> Data {
        var out = Data(magic)
        appendUInt64LE(0, to: &out) // 占位 indexOffset

        var indexBuf = Data()
        for item in files {
            let normalized = item.path.replacingOccurrences(of: "\\", with: "/")
            do { try Extract.assertSafeEntry(normalized) }
            catch { throw XP3Error.unsafePath(item.path) }

            let dataOffset = UInt64(out.count)
            let payload: Data
            if item.compress {
                payload = try zlibCompress(item.data)
            } else {
                payload = item.data
            }
            out.append(payload)

            var fileBody = Data()
            // info 块
            let utf16Units = Array(normalized.utf16)
            var infoBody = Data()
            appendUInt32LE(0, to: &infoBody) // flags = 0（未加密）
            appendUInt64LE(UInt64(item.data.count), to: &infoBody)
            appendUInt64LE(UInt64(payload.count), to: &infoBody)
            appendUInt16LE(UInt16(utf16Units.count), to: &infoBody)
            for unit in utf16Units {
                appendUInt16LE(unit, to: &infoBody)
            }
            fileBody.append(contentsOf: "info".utf8)
            appendUInt64LE(UInt64(infoBody.count), to: &fileBody)
            fileBody.append(infoBody)

            // segm 块
            var segmBody = Data()
            appendUInt32LE(item.compress ? 1 : 0, to: &segmBody)
            appendUInt64LE(dataOffset, to: &segmBody)
            appendUInt64LE(UInt64(item.data.count), to: &segmBody)
            appendUInt64LE(UInt64(payload.count), to: &segmBody)
            fileBody.append(contentsOf: "segm".utf8)
            appendUInt64LE(UInt64(segmBody.count), to: &fileBody)
            fileBody.append(segmBody)

            indexBuf.append(contentsOf: "File".utf8)
            appendUInt64LE(UInt64(fileBody.count), to: &indexBuf)
            indexBuf.append(fileBody)
        }

        let indexOffset = UInt64(out.count)
        let compressedIndex = try zlibCompress(indexBuf)
        out.append(1) // compressed index flag
        appendUInt64LE(UInt64(compressedIndex.count), to: &out)
        appendUInt64LE(UInt64(indexBuf.count), to: &out)
        out.append(compressedIndex)

        // 回填 indexOffset
        for i in 0..<8 {
            out[11 + i] = UInt8((indexOffset >> (i * 8)) & 0xFF)
        }
        return out
    }

    // MARK: - 内部解析

    private static func parseFileChunk(_ chunk: Data, totalArchiveSize: Int) throws -> XP3Entry? {
        var cursor = 0
        var path: String?
        var originalSize = 0
        var isEncrypted = false
        var segments: [XP3Segment] = []

        while cursor + 12 <= chunk.count {
            let subTag = String(decoding: chunk[cursor..<(cursor + 4)], as: UTF8.self)
            let subSize = Int(readUInt64LE(chunk, at: cursor + 4))
            let subStart = cursor + 12
            let subEnd = subStart + subSize
            guard subSize >= 0, subEnd <= chunk.count else {
                throw XP3Error.invalidHeader("子块越界：\(subTag)")
            }
            cursor = subEnd

            if subTag == "info", subSize >= 22 {
                let flags = readUInt32LE(chunk, at: subStart)
                isEncrypted = (flags & 0x8000_0000) != 0
                originalSize = Int(readUInt64LE(chunk, at: subStart + 4))
                let nameChars = Int(readUInt16LE(chunk, at: subStart + 20))
                let nameBytes = nameChars * 2
                guard subStart + 22 + nameBytes <= subEnd else {
                    throw XP3Error.invalidHeader("文件名长度越界")
                }
                let rawName = chunk.subdata(in: (subStart + 22)..<(subStart + 22 + nameBytes))
                if let decoded = String(data: rawName, encoding: .utf16LittleEndian) {
                    let normalized = decoded.replacingOccurrences(of: "\\", with: "/")
                    do { try Extract.assertSafeEntry(normalized) }
                    catch { throw XP3Error.unsafePath(decoded) }
                    path = normalized
                }
            } else if subTag == "segm" {
                var sPos = subStart
                while sPos + 28 <= subEnd {
                    let segFlags = readUInt32LE(chunk, at: sPos)
                    let segOffset = Int(readUInt64LE(chunk, at: sPos + 4))
                    let segOrig = Int(readUInt64LE(chunk, at: sPos + 12))
                    let segPacked = Int(readUInt64LE(chunk, at: sPos + 20))
                    guard segOffset >= 0, segPacked >= 0, segOffset + segPacked <= totalArchiveSize else {
                        throw XP3Error.invalidHeader("segm 偏移越界")
                    }
                    segments.append(XP3Segment(
                        isCompressed: (segFlags & 0x07) != 0,
                        offset: segOffset,
                        originalSize: segOrig,
                        packedSize: segPacked
                    ))
                    sPos += 28
                }
            }
        }

        guard let path else { return nil }
        return XP3Entry(path: path, originalSize: originalSize, isEncrypted: isEncrypted, segments: segments)
    }

    private static func zlibDecompress(_ data: Data, expectedSize: Int) throws -> Data {
        guard expectedSize > 0 else { return Data() }
        var destLen = uLongf(expectedSize)
        var out = Data(count: expectedSize)
        let status: Int32 = out.withUnsafeMutableBytes { dstPtr in
            data.withUnsafeBytes { srcPtr in
                guard let dst = dstPtr.bindMemory(to: Bytef.self).baseAddress,
                      let src = srcPtr.bindMemory(to: Bytef.self).baseAddress else {
                    return Z_DATA_ERROR
                }
                return uncompress(dst, &destLen, src, uLong(data.count))
            }
        }
        guard status == Z_OK else {
            throw XP3Error.decompressionFailed("zlib error \(status)")
        }
        out.count = Int(destLen)
        return out
    }

    private static func zlibCompress(_ data: Data) throws -> Data {
        let bound = compressBound(uLong(data.count))
        var destLen = uLongf(bound)
        var out = Data(count: Int(bound))
        let status: Int32 = out.withUnsafeMutableBytes { dstPtr in
            data.withUnsafeBytes { srcPtr in
                guard let dst = dstPtr.bindMemory(to: Bytef.self).baseAddress else {
                    return Z_DATA_ERROR
                }
                let src = srcPtr.bindMemory(to: Bytef.self).baseAddress
                return compress(dst, &destLen, src, uLong(data.count))
            }
        }
        guard status == Z_OK else {
            throw XP3Error.decompressionFailed("zlib compress error \(status)")
        }
        out.count = Int(destLen)
        return out
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for i in 0..<8 {
            value |= UInt64(data[offset + i]) << (i * 8)
        }
        return value
    }

    private static func appendUInt16LE(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private static func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        for i in 0..<4 {
            data.append(UInt8((value >> (i * 8)) & 0xFF))
        }
    }

    private static func appendUInt64LE(_ value: UInt64, to data: inout Data) {
        for i in 0..<8 {
            data.append(UInt8((value >> (i * 8)) & 0xFF))
        }
    }
}
