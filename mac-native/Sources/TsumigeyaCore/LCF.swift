// 只读 LCF 容器解析器（RPG Maker 2000/2003 的 .ldb/.lmt/.lsd）：BER 大端 7 位变长整数 + chunk 序列。
import Foundation

public struct LCFChunk: Sendable, Equatable {
    public let id: Int
    /// 数据在文件里的字节区间（不含 ID 与长度本身）。
    public let range: Range<Int>
}

public enum LCFError: LocalizedError, Sendable {
    case invalid(String)
    public var errorDescription: String? { if case .invalid(let message) = self { return message }; return nil }
}

public enum LCF {
    /// 大端 7 位变长整数。
    public static func readInt(_ bytes: [UInt8], _ offset: inout Int) throws -> Int {
        var value = 0
        for _ in 0..<5 {
            guard offset < bytes.count else { throw LCFError.invalid(L10n.string("整数在文件末尾被截断。")) }
            let byte = bytes[offset]; offset += 1
            value = (value << 7) | Int(byte & 0x7F)
            if byte & 0x80 == 0 { return value }
        }
        throw LCFError.invalid(L10n.string("压缩整数超过 5 字节。"))
    }

    /// 读一个 chunk 的 ID 与数据区间；返回 nil 表示到了序列结尾（ID 0）。
    public static func readChunk(_ bytes: [UInt8], _ offset: inout Int) throws -> LCFChunk? {
        let id = try readInt(bytes, &offset)
        if id == 0 { return nil }
        let length = try readInt(bytes, &offset)
        guard length >= 0, offset + length <= bytes.count else {
            throw LCFError.invalid(String(format: L10n.string("chunk %d 的长度超出文件。"), id))
        }
        let range = offset..<(offset + length)
        offset += length
        return LCFChunk(id: id, range: range)
    }

    /// 大端 7 位变长整数编码。
    public static func writeInt(_ value: Int, to out: inout [UInt8]) {
        let v = UInt32(bitPattern: Int32(clamping: value))
        var buf: [UInt8] = [UInt8(v & 0x7F)]
        var rem = v >> 7
        while rem > 0 {
            buf.append(UInt8((rem & 0x7F) | 0x80))
            rem >>= 7
        }
        out.append(contentsOf: buf.reversed())
    }

    public static func encodeInt(_ value: Int) -> [UInt8] {
        var out: [UInt8] = []
        writeInt(value, to: &out)
        return out
    }

    /// 写一个 chunk（ID + 长度 + 正文）。
    public static func writeChunk(id: Int, payload: [UInt8], to out: inout [UInt8]) {
        writeInt(id, to: &out)
        writeInt(payload.count, to: &out)
        out.append(contentsOf: payload)
    }

    /// 写带长度前缀的文件头魔数。
    public static func writeHeader(_ magic: String, to out: inout [UInt8]) {
        let bytes = Array(magic.utf8)
        writeInt(bytes.count, to: &out)
        out.append(contentsOf: bytes)
    }

    /// 2000 用 ANSI／GBK，2003 与新版工具可能写 UTF-8；两种都试。
    public static func decode(_ raw: [UInt8]) -> String {
        let data = Data(raw)
        if let text = String(data: data, encoding: .utf8) { return text }
        let gbk = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let text = String(data: data, encoding: String.Encoding(rawValue: gbk)) { return text }
        if let text = String(data: data, encoding: .shiftJIS) { return text }
        return String(decoding: raw, as: UTF8.self)
    }
}

public extension LCF {
    /// 判断并剥掉文件头，返回字节与正文起点。
    static func open(_ data: Data, expecting magic: String) throws -> (bytes: [UInt8], bodyStart: Int) {
        let bytes = Array(data)
        var offset = 0
        let length = try readInt(bytes, &offset)
        guard length > 0, offset + length <= bytes.count else {
            throw LCFError.invalid(L10n.string("文件头长度非法。"))
        }
        let header = String(decoding: bytes[offset..<(offset + length)], as: UTF8.self)
        guard header == magic else {
            throw LCFError.invalid(String(format: L10n.string("文件头是 %@，不是 %@。"), header, magic))
        }
        return (bytes, offset + length)
    }
}
