// 纯 Swift RGSS 加密归档（.rgssad / .rgss2a / .rgss3a）只读解析与解密器（兼容 macOS / iOS）。
// 支持 RPG Maker XP/VX（版本 1）与 VX Ace（版本 3）归档，不修改原文件。
import Foundation

public enum RGSSArchiveError: Error, LocalizedError, Sendable, Equatable {
    case invalidArchive(String)
    case entryNotFound(String)
    case limitExceeded(String)
    case ioFailed(String)

    public var message: String {
        switch self {
        case .invalidArchive(let detail):
            return String(format: L10n.string("无效的 RGSS 归档：%@"), detail)
        case .entryNotFound(let path):
            return String(format: L10n.string("RGSS 归档中找不到文件：%@"), path)
        case .limitExceeded(let detail):
            return String(format: L10n.string("RGSS 归档超出安全限制：%@"), detail)
        case .ioFailed(let detail):
            return String(format: L10n.string("RGSS 归档读取失败：%@"), detail)
        }
    }

    public var errorDescription: String? { message }
}

public struct RGSSArchiveEntry: Sendable, Equatable {
    public let path: String
    public let offset: Int
    public let size: Int
    public let key: UInt32

    public init(path: String, offset: Int, size: Int, key: UInt32) {
        self.path = path
        self.offset = offset
        self.size = size
        self.key = key
    }
}

public struct RGSSArchive: Sendable, Equatable {
    public static let maxEntryCount = 100_000
    public static let maxSingleFileBytes = 64 * 1024 * 1024
    private static let magic: [UInt8] = Array("RGSSAD\0".utf8)
    private static let v1InitialKey: UInt32 = 0xDEAD_CAFE

    public let version: UInt8
    public let entries: [RGSSArchiveEntry]
    private let entryMap: [String: RGSSArchiveEntry]

    public init(version: UInt8, entries: [RGSSArchiveEntry]) {
        self.version = version
        self.entries = entries
        var map: [String: RGSSArchiveEntry] = [:]
        map.reserveCapacity(entries.count)
        for entry in entries {
            map[entry.path.lowercased()] = entry
        }
        self.entryMap = map
    }

    public static func inspect(at url: URL) throws -> RGSSArchive {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw RGSSArchiveError.ioFailed(error.localizedDescription)
        }
        return try inspect(data)
    }

    public static func inspect(_ data: Data) throws -> RGSSArchive {
        guard data.count >= 8 else {
            throw RGSSArchiveError.invalidArchive("文件长度不足 8 字节")
        }
        for i in 0..<7 where data[i] != magic[i] {
            throw RGSSArchiveError.invalidArchive("缺少 RGSSAD 文件头")
        }
        let version = data[7]
        switch version {
        case 1:
            return try parseV1(data)
        case 3:
            return try parseV3(data)
        default:
            throw RGSSArchiveError.invalidArchive("不支持的 RGSS 归档版本：\(version)")
        }
    }

    public func readFile(_ path: String, from data: Data) throws -> Data {
        let normalized = path.replacingOccurrences(of: "\\", with: "/").lowercased()
        guard let entry = entryMap[normalized] else {
            throw RGSSArchiveError.entryNotFound(path)
        }
        return try readEntry(entry, from: data)
    }

    public func readEntry(_ entry: RGSSArchiveEntry, from data: Data) throws -> Data {
        guard entry.size >= 0, entry.size <= Self.maxSingleFileBytes else {
            throw RGSSArchiveError.limitExceeded(entry.path)
        }
        let end = entry.offset + entry.size
        guard entry.offset >= 8, end <= data.count else {
            throw RGSSArchiveError.invalidArchive("文件偏移越界：\(entry.path)")
        }
        let encrypted = data.subdata(in: entry.offset..<end)
        return Self.transformPayload(encrypted, key: entry.key)
    }

    /// 按版本 1（.rgssad/.rgss2a）或版本 3（.rgss3a）打包（供单测使用）。
    public static func pack(version: UInt8, files: [(path: String, data: Data)], seed: UInt32 = 0x1234_5678) throws -> Data {
        var out = Data(magic)
        out.append(version)

        if version == 1 {
            var key = v1InitialKey
            for (rawPath, payload) in files {
                let pathBytes = Array(rawPath.replacingOccurrences(of: "/", with: "\\").utf8)
                appendUInt32LE(UInt32(pathBytes.count) ^ advanceV1Key(&key), to: &out)
                for byte in pathBytes {
                    out.append(byte ^ UInt8(advanceV1Key(&key) & 0xFF))
                }
                appendUInt32LE(UInt32(payload.count) ^ advanceV1Key(&key), to: &out)
                out.append(transformPayload(payload, key: key))
            }
            return out
        }

        if version == 3 {
            appendUInt32LE(seed, to: &out)
            let baseKey = seed &* 9 &+ 3
            var headerSize = 12
            for (rawPath, _) in files {
                let pathBytes = Array(rawPath.replacingOccurrences(of: "/", with: "\\").utf8)
                headerSize += 16 + pathBytes.count
            }
            headerSize += 16 // 结束标记（offset = 0）

            var dataCursor = headerSize
            var body = Data()
            for (index, (rawPath, payload)) in files.enumerated() {
                let pathBytes = Array(rawPath.replacingOccurrences(of: "/", with: "\\").utf8)
                let fileKey = UInt32(0x1357_2468) &+ UInt32(index) &* 17
                appendUInt32LE(UInt32(dataCursor) ^ baseKey, to: &out)
                appendUInt32LE(UInt32(payload.count) ^ baseKey, to: &out)
                appendUInt32LE(fileKey ^ baseKey, to: &out)
                appendUInt32LE(UInt32(pathBytes.count) ^ baseKey, to: &out)
                for (i, byte) in pathBytes.enumerated() {
                    let k = UInt8((baseKey >> ((i % 4) * 8)) & 0xFF)
                    out.append(byte ^ k)
                }
                body.append(transformPayload(payload, key: fileKey))
                dataCursor += payload.count
            }
            // 终止项：解密后 offset == 0
            appendUInt32LE(0 ^ baseKey, to: &out)
            appendUInt32LE(0 ^ baseKey, to: &out)
            appendUInt32LE(0 ^ baseKey, to: &out)
            appendUInt32LE(0 ^ baseKey, to: &out)
            out.append(body)
            return out
        }

        throw RGSSArchiveError.invalidArchive("不支持的打包版本：\(version)")
    }

    // MARK: - 内部解析

    private static func parseV1(_ data: Data) throws -> RGSSArchive {
        var pos = 8
        var key = v1InitialKey
        var entries: [RGSSArchiveEntry] = []

        while pos < data.count {
            guard pos + 4 <= data.count else {
                throw RGSSArchiveError.invalidArchive("v1 条目头不完整")
            }
            let nameLen = Int(readUInt32LE(data, at: pos) ^ advanceV1Key(&key))
            pos += 4
            guard nameLen > 0, nameLen <= 4096, pos + nameLen + 4 <= data.count else {
                throw RGSSArchiveError.invalidArchive("v1 文件名长度异常")
            }

            var nameBytes = [UInt8](repeating: 0, count: nameLen)
            for i in 0..<nameLen {
                nameBytes[i] = data[pos + i] ^ UInt8(advanceV1Key(&key) & 0xFF)
            }
            pos += nameLen

            let size = Int(readUInt32LE(data, at: pos) ^ advanceV1Key(&key))
            pos += 4
            guard size >= 0, pos + size <= data.count else {
                throw RGSSArchiveError.invalidArchive("v1 文件体长度越界")
            }

            let rawName = String(decoding: nameBytes, as: UTF8.self)
            let normalized = rawName.replacingOccurrences(of: "\\", with: "/")
            guard entries.count < maxEntryCount else {
                throw RGSSArchiveError.limitExceeded("条目数量超过 \(maxEntryCount)")
            }
            entries.append(RGSSArchiveEntry(path: normalized, offset: pos, size: size, key: key))
            pos += size
        }
        return RGSSArchive(version: 1, entries: entries)
    }

    private static func parseV3(_ data: Data) throws -> RGSSArchive {
        guard data.count >= 12 else {
            throw RGSSArchiveError.invalidArchive("v3 缺少密钥字段")
        }
        let seed = readUInt32LE(data, at: 8)
        let baseKey = seed &* 9 &+ 3
        var pos = 12
        var entries: [RGSSArchiveEntry] = []

        while pos + 16 <= data.count {
            let offset = Int(readUInt32LE(data, at: pos) ^ baseKey)
            let size = Int(readUInt32LE(data, at: pos + 4) ^ baseKey)
            let fileKey = readUInt32LE(data, at: pos + 8) ^ baseKey
            let nameLen = Int(readUInt32LE(data, at: pos + 12) ^ baseKey)
            pos += 16

            if offset == 0 {
                break
            }
            guard nameLen > 0, nameLen <= 4096, pos + nameLen <= data.count else {
                throw RGSSArchiveError.invalidArchive("v3 文件名长度异常")
            }
            var nameBytes = [UInt8](repeating: 0, count: nameLen)
            for i in 0..<nameLen {
                let k = UInt8((baseKey >> ((i % 4) * 8)) & 0xFF)
                nameBytes[i] = data[pos + i] ^ k
            }
            pos += nameLen

            guard offset >= 12, size >= 0, offset + size <= data.count else {
                throw RGSSArchiveError.invalidArchive("v3 文件偏移越界")
            }
            guard entries.count < maxEntryCount else {
                throw RGSSArchiveError.limitExceeded("条目数量超过 \(maxEntryCount)")
            }
            let rawName = String(decoding: nameBytes, as: UTF8.self)
            let normalized = rawName.replacingOccurrences(of: "\\", with: "/")
            entries.append(RGSSArchiveEntry(path: normalized, offset: offset, size: size, key: fileKey))
        }
        return RGSSArchive(version: 3, entries: entries)
    }

    private static func advanceV1Key(_ key: inout UInt32) -> UInt32 {
        let current = key
        key = key &* 7 &+ 3
        return current
    }

    private static func transformPayload(_ input: Data, key initialKey: UInt32) -> Data {
        var out = Data(count: input.count)
        var key = initialKey
        out.withUnsafeMutableBytes { dst in
            input.withUnsafeBytes { src in
                guard let dstPtr = dst.bindMemory(to: UInt8.self).baseAddress,
                      let srcPtr = src.bindMemory(to: UInt8.self).baseAddress else { return }
                for i in 0..<input.count {
                    let j = i & 3
                    if i > 0 && j == 0 {
                        key = key &* 7 &+ 3
                    }
                    let mask = UInt8((key >> (j * 8)) & 0xFF)
                    dstPtr[i] = srcPtr[i] ^ mask
                }
            }
        }
        return out
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1]) << 8
        let b2 = UInt32(data[offset + 2]) << 16
        let b3 = UInt32(data[offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    private static func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }
}
