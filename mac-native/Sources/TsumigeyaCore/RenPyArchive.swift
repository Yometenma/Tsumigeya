// 纯 Swift Ren'Py RPA-2.0 / RPA-3.0 只读归档解析器（兼容 macOS / iOS）。
// 使用受限 Python Pickle 子集解码索引表（仅允许 dict/list/tuple/int/str/bytes），彻底规避 pickle 代码执行风险。
import Compression
import Foundation

public enum RenPyArchiveError: Error, LocalizedError, Sendable, Equatable {
    case invalidArchive(String)
    case entryNotFound(String)
    case limitExceeded(String)
    case ioFailed(String)

    public var message: String {
        switch self {
        case .invalidArchive(let detail):
            return String(format: L10n.string("无效的 RPA 归档：%@"), detail)
        case .entryNotFound(let path):
            return String(format: L10n.string("RPA 归档中找不到文件：%@"), path)
        case .limitExceeded(let detail):
            return String(format: L10n.string("RPA 归档超出安全限制：%@"), detail)
        case .ioFailed(let detail):
            return String(format: L10n.string("RPA 归档读取失败：%@"), detail)
        }
    }

    public var errorDescription: String? { message }
}

public struct RenPyArchiveEntry: Sendable, Equatable {
    public let path: String
    public let offset: Int
    public let length: Int
    public let prefix: Data

    public init(path: String, offset: Int, length: Int, prefix: Data = Data()) {
        self.path = path
        self.offset = offset
        self.length = length
        self.prefix = prefix
    }
}

public struct RenPyArchive: Sendable, Equatable {
    public static let maxIndexBytes = 64 * 1024 * 1024
    public static let maxEntryCount = 100_000
    public static let maxSingleFileBytes = 64 * 1024 * 1024

    public let version: String
    public let entries: [RenPyArchiveEntry]
    private let entryMap: [String: RenPyArchiveEntry]

    public init(version: String, entries: [RenPyArchiveEntry]) {
        self.version = version
        self.entries = entries
        var map: [String: RenPyArchiveEntry] = [:]
        map.reserveCapacity(entries.count)
        for entry in entries {
            map[entry.path] = entry
        }
        self.entryMap = map
    }

    public static func inspect(at url: URL) throws -> RenPyArchive {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw RenPyArchiveError.ioFailed(error.localizedDescription)
        }
        return try inspect(data)
    }

    public static func inspect(_ data: Data) throws -> RenPyArchive {
        guard let newlineIdx = data.firstIndex(of: 0x0A), newlineIdx < 128 else {
            throw RenPyArchiveError.invalidArchive("缺少 RPA 文件头")
        }
        guard let headerLine = String(data: data.subdata(in: 0..<newlineIdx), encoding: .ascii) else {
            throw RenPyArchiveError.invalidArchive("文件头编码无效")
        }
        let parts = headerLine.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        let version: String
        let indexOffset: Int
        let key: UInt64

        if parts.count == 3, parts[0] == "RPA-3.0" {
            guard let off = UInt64(parts[1], radix: 16),
                  let k = UInt64(parts[2], radix: 16),
                  off <= UInt64(data.count) else {
                throw RenPyArchiveError.invalidArchive("RPA-3.0 头部偏移或密钥无效")
            }
            version = "RPA-3.0"
            indexOffset = Int(off)
            key = k
        } else if parts.count == 2, parts[0] == "RPA-2.0" {
            guard let off = UInt64(parts[1], radix: 16),
                  off <= UInt64(data.count) else {
                throw RenPyArchiveError.invalidArchive("RPA-2.0 头部偏移无效")
            }
            version = "RPA-2.0"
            indexOffset = Int(off)
            key = 0
        } else {
            throw RenPyArchiveError.invalidArchive("不支持的 RPA 版本：\(headerLine)")
        }

        guard indexOffset > newlineIdx, indexOffset < data.count else {
            throw RenPyArchiveError.invalidArchive("索引偏移越界")
        }
        let compressedIndex = data.subdata(in: indexOffset..<data.count)
        let pickledIndex = try decompressZlib(compressedIndex, maxOutputBytes: maxIndexBytes)
        let decoded = try RestrictedPickle.decode(pickledIndex)

        guard case .dict(let pairs) = decoded else {
            throw RenPyArchiveError.invalidArchive("索引根节点不是字典")
        }
        guard pairs.count <= maxEntryCount else {
            throw RenPyArchiveError.limitExceeded("条目数量超过 \(maxEntryCount)")
        }

        var entries: [RenPyArchiveEntry] = []
        entries.reserveCapacity(pairs.count)
        for (rawKey, rawVal) in pairs {
            guard let name = rawKey.stringValue else { continue }
            let normalized = name.replacingOccurrences(of: "\\", with: "/")
            guard case .list(let records) = rawVal, let first = records.first else { continue }
            let items: [PickleValue]
            switch first {
            case .tuple(let t): items = t
            case .list(let l): items = l
            default: continue
            }
            guard items.count >= 2,
                  let rawOff = items[0].uint64Value,
                  let rawLen = items[1].uint64Value else { continue }
            let off = rawOff ^ key
            let len = rawLen ^ key
            guard off <= UInt64(data.count), len <= UInt64(data.count), off + len <= UInt64(data.count) else {
                throw RenPyArchiveError.invalidArchive("条目偏移越界：\(normalized)")
            }
            let prefix: Data
            if items.count >= 3 {
                prefix = items[2].bytesValue ?? Data()
            } else {
                prefix = Data()
            }
            entries.append(RenPyArchiveEntry(path: normalized, offset: Int(off), length: Int(len), prefix: prefix))
        }
        entries.sort { $0.path < $1.path }
        return RenPyArchive(version: version, entries: entries)
    }

    public func readFile(_ path: String, from data: Data) throws -> Data {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        guard let entry = entryMap[normalized] else {
            throw RenPyArchiveError.entryNotFound(path)
        }
        return try readEntry(entry, from: data)
    }

    public func readEntry(_ entry: RenPyArchiveEntry, from data: Data) throws -> Data {
        guard entry.length >= 0, entry.length + entry.prefix.count <= Self.maxSingleFileBytes else {
            throw RenPyArchiveError.limitExceeded(entry.path)
        }
        let end = entry.offset + entry.length
        guard entry.offset >= 0, end <= data.count else {
            throw RenPyArchiveError.invalidArchive("读取越界：\(entry.path)")
        }
        if entry.prefix.isEmpty {
            return data.subdata(in: entry.offset..<end)
        }
        var out = entry.prefix
        out.append(data.subdata(in: entry.offset..<end))
        return out
    }

    /// 构造 RPA-3.0 归档（供单测使用）。
    public static func packRPA3(files: [(path: String, data: Data)], key: UInt32 = 0x42424242) throws -> Data {
        var body = Data()
        let placeholder = "RPA-3.0 0000000000000000 00000000\n"
        body.append(Data(placeholder.utf8))

        var indexEntries: [(path: String, offset: UInt64, length: UInt64)] = []
        for (path, payload) in files {
            let offset = UInt64(body.count)
            body.append(payload)
            indexEntries.append((path, offset ^ UInt64(key), UInt64(payload.count) ^ UInt64(key)))
        }

        let indexOffset = body.count
        let pickled = RestrictedPickle.encodeIndex(indexEntries)
        let compressed = try compressZlib(pickled)
        body.append(compressed)

        let header = String(format: "RPA-3.0 %016llx %08x\n", UInt64(indexOffset), key)
        body.replaceSubrange(0..<placeholder.utf8.count, with: Data(header.utf8))
        return body
    }

    // MARK: - Zlib（基于系统 Compression 框架，剥离 2 字节 zlib 头与 4 字节 adler32 尾）

    static func decompressZlib(_ input: Data, maxOutputBytes: Int) throws -> Data {
        guard input.count >= 6 else {
            throw RenPyArchiveError.invalidArchive("zlib 索引数据过短")
        }
        let cmf = input[input.startIndex]
        let flg = input[input.startIndex + 1]
        guard (cmf & 0x0F) == 8, ((UInt16(cmf) << 8 | UInt16(flg)) % 31) == 0 else {
            throw RenPyArchiveError.invalidArchive("zlib 头部校验失败")
        }
        let hasDict = (flg & 0x20) != 0
        let payloadStart = input.startIndex + (hasDict ? 6 : 2)
        let payloadEnd = input.endIndex - 4
        guard payloadStart < payloadEnd else {
            throw RenPyArchiveError.invalidArchive("zlib 负载为空")
        }

        let rawDeflate = input.subdata(in: payloadStart..<payloadEnd)
        var capacity = max(4096, rawDeflate.count * 4)
        while capacity <= maxOutputBytes {
            var output = Data(count: capacity)
            let decodedCount = output.withUnsafeMutableBytes { dst in
                rawDeflate.withUnsafeBytes { src in
                    guard let dstPtr = dst.bindMemory(to: UInt8.self).baseAddress,
                          let srcPtr = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(
                        dstPtr, capacity,
                        srcPtr, rawDeflate.count,
                        nil, COMPRESSION_ZLIB
                    )
                }
            }
            if decodedCount > 0 && decodedCount < capacity {
                output.count = decodedCount
                return output
            }
            if capacity == maxOutputBytes { break }
            capacity = min(maxOutputBytes, capacity * 2)
        }
        throw RenPyArchiveError.invalidArchive("zlib 索引解压失败或超过上限")
    }

    static func compressZlib(_ input: Data) throws -> Data {
        let dstCapacity = max(64, input.count + 64)
        var raw = Data(count: dstCapacity)
        let encodedCount = raw.withUnsafeMutableBytes { dst in
            input.withUnsafeBytes { src in
                guard let dstPtr = dst.bindMemory(to: UInt8.self).baseAddress,
                      let srcPtr = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(
                    dstPtr, dstCapacity,
                    srcPtr, input.count,
                    nil, COMPRESSION_ZLIB
                )
            }
        }
        guard encodedCount > 0 else {
            throw RenPyArchiveError.invalidArchive("zlib 压缩失败")
        }
        raw.count = encodedCount

        var out = Data([0x78, 0x9C])
        out.append(raw)
        let checksum = adler32(input)
        out.append(UInt8((checksum >> 24) & 0xFF))
        out.append(UInt8((checksum >> 16) & 0xFF))
        out.append(UInt8((checksum >> 8) & 0xFF))
        out.append(UInt8(checksum & 0xFF))
        return out
    }

    private static func adler32(_ data: Data) -> UInt32 {
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in data {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        return (b << 16) | a
    }
}

// MARK: - 受限 Python Pickle 子集解码器（仅支持 RPA 索引所需的数据类型）

private indirect enum PickleValue {
    case mark
    case int(Int64)
    case string(String)
    case bytes(Data)
    case list([PickleValue])
    case tuple([PickleValue])
    case dict([(PickleValue, PickleValue)])

    var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .bytes(let d): return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1)
        default: return nil
        }
    }

    var bytesValue: Data? {
        switch self {
        case .bytes(let d): return d
        case .string(let s): return Data(s.utf8)
        default: return nil
        }
    }

    var uint64Value: UInt64? {
        if case .int(let v) = self, v >= 0 { return UInt64(v) }
        return nil
    }
}

private enum RestrictedPickle {
    static func decode(_ data: Data) throws -> PickleValue {
        let bytes = Array(data)
        var pos = 0
        var stack: [PickleValue] = []
        var memo: [Int: PickleValue] = [:]

        func readByte() throws -> UInt8 {
            guard pos < bytes.count else { throw RenPyArchiveError.invalidArchive("Pickle 数据提前结束") }
            defer { pos += 1 }
            return bytes[pos]
        }
        func readSlice(_ n: Int) throws -> ArraySlice<UInt8> {
            guard n >= 0, pos + n <= bytes.count else { throw RenPyArchiveError.invalidArchive("Pickle 切片越界") }
            defer { pos += n }
            return bytes[pos..<(pos + n)]
        }
        func readUInt16LE() throws -> Int {
            let s = try readSlice(2)
            let i = s.startIndex
            return Int(s[i]) | (Int(s[i + 1]) << 8)
        }
        func readUInt32LE() throws -> Int {
            let s = try readSlice(4)
            let i = s.startIndex
            let v = UInt32(s[i]) | (UInt32(s[i + 1]) << 8) | (UInt32(s[i + 2]) << 16) | (UInt32(s[i + 3]) << 24)
            return Int(v)
        }
        func readInt32LE() throws -> Int64 {
            let s = try readSlice(4)
            let i = s.startIndex
            let v = UInt32(s[i]) | (UInt32(s[i + 1]) << 8) | (UInt32(s[i + 2]) << 16) | (UInt32(s[i + 3]) << 24)
            return Int64(Int32(bitPattern: v))
        }
        func readUInt64LE() throws -> Int {
            let s = try readSlice(8)
            let i = s.startIndex
            var v: UInt64 = 0
            for k in 0..<8 { v |= UInt64(s[i + k]) << (k * 8) }
            guard v <= UInt64(Int.max) else { throw RenPyArchiveError.invalidArchive("Pickle 长度溢出") }
            return Int(v)
        }
        func popMarkItems() throws -> [PickleValue] {
            guard let idx = stack.lastIndex(where: { if case .mark = $0 { return true }; return false }) else {
                throw RenPyArchiveError.invalidArchive("Pickle 缺少 MARK")
            }
            let items = Array(stack[(idx + 1)...])
            stack.removeSubrange(idx...)
            return items
        }
        func decodeLong(_ slice: ArraySlice<UInt8>) -> Int64 {
            guard !slice.isEmpty else { return 0 }
            let negative = (slice.last! & 0x80) != 0
            var result: UInt64 = negative ? UInt64.max : 0
            let count = min(8, slice.count)
            for k in 0..<count {
                let byte = UInt64(slice[slice.startIndex + k])
                let mask = ~(UInt64(0xFF) << (k * 8))
                result = (result & mask) | (byte << (k * 8))
            }
            return Int64(bitPattern: result)
        }

        while pos < bytes.count {
            let op = try readByte()
            switch op {
            case 0x80: // PROTO
                _ = try readByte()
            case 0x95: // FRAME
                _ = try readSlice(8)
            case 0x2E: // STOP
                guard let top = stack.last else { throw RenPyArchiveError.invalidArchive("Pickle 空栈结束") }
                return top
            case 0x28: // MARK
                stack.append(.mark)
            case 0x7D: // EMPTY_DICT
                stack.append(.dict([]))
            case 0x5D: // EMPTY_LIST
                stack.append(.list([]))
            case 0x29: // EMPTY_TUPLE
                stack.append(.tuple([]))
            case 0x74: // TUPLE
                stack.append(.tuple(try popMarkItems()))
            case 0x85: // TUPLE1
                guard let a = stack.popLast() else { throw RenPyArchiveError.invalidArchive("TUPLE1 栈不足") }
                stack.append(.tuple([a]))
            case 0x86: // TUPLE2
                guard stack.count >= 2 else { throw RenPyArchiveError.invalidArchive("TUPLE2 栈不足") }
                let b = stack.removeLast(), a = stack.removeLast()
                stack.append(.tuple([a, b]))
            case 0x87: // TUPLE3
                guard stack.count >= 3 else { throw RenPyArchiveError.invalidArchive("TUPLE3 栈不足") }
                let c = stack.removeLast(), b = stack.removeLast(), a = stack.removeLast()
                stack.append(.tuple([a, b, c]))
            case 0x61: // APPEND
                guard stack.count >= 2 else { throw RenPyArchiveError.invalidArchive("APPEND 栈不足") }
                let item = stack.removeLast()
                guard case .list(var list) = stack.removeLast() else { throw RenPyArchiveError.invalidArchive("APPEND 目标非列表") }
                list.append(item)
                stack.append(.list(list))
            case 0x65: // APPENDS
                let items = try popMarkItems()
                guard case .list(var list) = stack.popLast() else { throw RenPyArchiveError.invalidArchive("APPENDS 目标非列表") }
                list.append(contentsOf: items)
                stack.append(.list(list))
            case 0x73: // SETITEM
                guard stack.count >= 3 else { throw RenPyArchiveError.invalidArchive("SETITEM 栈不足") }
                let val = stack.removeLast(), key = stack.removeLast()
                guard case .dict(var dict) = stack.removeLast() else { throw RenPyArchiveError.invalidArchive("SETITEM 目标非字典") }
                dict.append((key, val))
                stack.append(.dict(dict))
            case 0x75: // SETITEMS
                let items = try popMarkItems()
                guard items.count % 2 == 0, case .dict(var dict) = stack.popLast() else {
                    throw RenPyArchiveError.invalidArchive("SETITEMS 目标或键值不成对")
                }
                for idx in stride(from: 0, to: items.count, by: 2) {
                    dict.append((items[idx], items[idx + 1]))
                }
                stack.append(.dict(dict))
            case 0x71: // BINPUT
                let key = Int(try readByte())
                if let top = stack.last { memo[key] = top }
            case 0x72: // LONG_BINPUT
                let key = try readUInt32LE()
                if let top = stack.last { memo[key] = top }
            case 0x94: // MEMOIZE
                if let top = stack.last { memo[memo.count] = top }
            case 0x68: // BINGET
                let key = Int(try readByte())
                guard let val = memo[key] else { throw RenPyArchiveError.invalidArchive("BINGET 键不存在") }
                stack.append(val)
            case 0x6A: // LONG_BINGET
                let key = try readUInt32LE()
                guard let val = memo[key] else { throw RenPyArchiveError.invalidArchive("LONG_BINGET 键不存在") }
                stack.append(val)
            case 0x4B: // BININT1
                stack.append(.int(Int64(try readByte())))
            case 0x4D: // BININT2
                stack.append(.int(Int64(try readUInt16LE())))
            case 0x4A: // BININT
                stack.append(.int(try readInt32LE()))
            case 0x8A: // LONG1
                let n = Int(try readByte())
                stack.append(.int(decodeLong(try readSlice(n))))
            case 0x8B: // LONG4
                let n = try readUInt32LE()
                stack.append(.int(decodeLong(try readSlice(n))))
            case 0x58: // BINUNICODE
                let n = try readUInt32LE()
                let s = String(decoding: try readSlice(n), as: UTF8.self)
                stack.append(.string(s))
            case 0x8C: // SHORT_BINUNICODE
                let n = Int(try readByte())
                let s = String(decoding: try readSlice(n), as: UTF8.self)
                stack.append(.string(s))
            case 0x8D: // BINUNICODE8
                let n = try readUInt64LE()
                let s = String(decoding: try readSlice(n), as: UTF8.self)
                stack.append(.string(s))
            case 0x54: // BINSTRING
                let n = try readUInt32LE()
                let d = Data(try readSlice(n))
                stack.append(.string(String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) ?? ""))
            case 0x55: // SHORT_BINSTRING
                let n = Int(try readByte())
                let d = Data(try readSlice(n))
                stack.append(.string(String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) ?? ""))
            case 0x42: // BINBYTES
                let n = try readUInt32LE()
                stack.append(.bytes(Data(try readSlice(n))))
            case 0x43: // SHORT_BINBYTES
                let n = Int(try readByte())
                stack.append(.bytes(Data(try readSlice(n))))
            case 0x8E: // BINBYTES8
                let n = try readUInt64LE()
                stack.append(.bytes(Data(try readSlice(n))))
            default:
                throw RenPyArchiveError.invalidArchive(String(format: "不支持的 Pickle 操作码 0x%02X", op))
            }
        }
        throw RenPyArchiveError.invalidArchive("Pickle 缺少 STOP 结束标记")
    }

    /// 构造协议 2 索引字典 `{ path: [(offset, length, b"")] }`（供单测使用）。
    static func encodeIndex(_ entries: [(path: String, offset: UInt64, length: UInt64)]) -> Data {
        var out = Data([0x80, 0x02, 0x7D, 0x28]) // PROTO 2, EMPTY_DICT, MARK
        for item in entries {
            let nameBytes = Data(item.path.utf8)
            out.append(0x58) // BINUNICODE
            appendUInt32LE(UInt32(nameBytes.count), to: &out)
            out.append(nameBytes)
            out.append(0x5D) // EMPTY_LIST
            appendInt(item.offset, to: &out)
            appendInt(item.length, to: &out)
            out.append(contentsOf: [0x55, 0x00]) // SHORT_BINSTRING ""
            out.append(0x87) // TUPLE3
            out.append(0x61) // APPEND
        }
        out.append(contentsOf: [0x75, 0x2E]) // SETITEMS, STOP
        return out
    }

    private static func appendInt(_ value: UInt64, to out: inout Data) {
        if value <= 0x7FFF_FFFF {
            out.append(0x4A) // BININT
            appendUInt32LE(UInt32(value), to: &out)
        } else {
            var v = value
            var buf: [UInt8] = []
            while v > 0 {
                buf.append(UInt8(v & 0xFF))
                v >>= 8
            }
            if (buf.last ?? 0) & 0x80 != 0 { buf.append(0x00) }
            out.append(0x8A) // LONG1
            out.append(UInt8(buf.count))
            out.append(contentsOf: buf)
        }
    }

    private static func appendUInt32LE(_ value: UInt32, to out: inout Data) {
        out.append(UInt8(value & 0xFF))
        out.append(UInt8((value >> 8) & 0xFF))
        out.append(UInt8((value >> 16) & 0xFF))
        out.append(UInt8((value >> 24) & 0xFF))
    }
}
