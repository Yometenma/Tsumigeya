// 最小可用的 zip 写入器（只写不压，存储模式）。
//
// 自己写 zip 是为了控制通用标志位 0x800（文件名是 UTF-8）。系统 `ditto -c -k` 与 `zip -r`
// 写入的字节本身是 UTF-8，却不置该标志位，解压端按 CP437 解析会得到乱码；
// 本项目的游戏与存档文件名多为日文/中文，编码一乱导入时文件名就对不上清单。
//
// 存档已被游戏自己压缩过（`.rpgsave` 是 LZString 压缩后的 base64，`.rvdata2` 有内部压缩），
// 再套一层 deflate 收益很小，而压缩实现出错会导致包打不开，因此统一用 stored。
//
// 格式要点：本地文件头 PK\x03\x04 + 中央目录 PK\x01\x02 + 结尾记录 PK\x05\x06；
// 时间戳用 DOS 格式（2 字节时间 + 2 字节日期）；压缩方法 0 = stored；
// CRC32 必须正确（部分解压工具会校验）。
//
// 验证范围：Python `zipfile`（utf8=True）与 `ditto -x`（访达双击走的就是它）都能正确还原
// 中日文文件名；Info-ZIP 的 `unzip` 按终端 locale 解析文件名，`LANG=C` 下显示问号，
// 是该工具自身的已知缺陷，不为迁就它改格式。
import Foundation

public enum ZipWriter {

    /// 一个要写入的文件。
    public struct Entry {
        /// 包内路径（如 `saves/file1.rpgsave`）。
        public let path: String
        /// 文件内容。
        public let data: [UInt8]
        /// 修改时间（写进 DOS 时间戳）。
        public let modified: Date?

        public init(path: String, data: [UInt8], modified: Date? = nil) {
            self.path = path
            self.data = data
            self.modified = modified
        }
    }

    /// 写一个 zip 到指定路径。
    ///
    /// - Returns: 成功返回 nil；失败返回错误说明
    public static func write(entries: [Entry], to destination: String) -> String? {
        var out = Data()

        // 中央目录要记录每个条目的偏移与大小
        struct CentralRecord {
            let pathBytes: [UInt8]
            let crc: UInt32
            let size: UInt32
            let offset: UInt32
            let dosTime: UInt16
            let dosDate: UInt16
        }
        var central: [CentralRecord] = []

        // ---- 逐条目写本地头 + 数据 ----
        for entry in entries {
            let offset = UInt32(out.count)
            let pathBytes = [UInt8](entry.path.utf8)
            let size = UInt32(entry.data.count)
            let crc = CRC32.compute(entry.data)
            let (dosTime, dosDate) = dosTimestamp(entry.modified ?? Date())

            // 本地文件头（30 字节固定 + 文件名）
            out.append(contentsOf: [0x50, 0x4B, 0x03, 0x04])  // PK\3\4
            out.append(contentsOf: le16(20))                  // version needed
            // 0x0800 = 文件名是 UTF-8，这是本文件存在的唯一理由
            out.append(contentsOf: le16(0x0800))
            out.append(contentsOf: le16(0))                   // 压缩方法 0 = 存储
            out.append(contentsOf: le16(dosTime))
            out.append(contentsOf: le16(dosDate))
            out.append(contentsOf: le32(crc))
            out.append(contentsOf: le32(size))                // 压缩后大小
            out.append(contentsOf: le32(size))                // 原始大小
            out.append(contentsOf: le16(UInt16(pathBytes.count)))
            out.append(contentsOf: le16(0))                   // extra field 长度
            out.append(contentsOf: pathBytes)
            out.append(contentsOf: entry.data)

            central.append(CentralRecord(
                pathBytes: pathBytes, crc: crc, size: size,
                offset: offset, dosTime: dosTime, dosDate: dosDate))
        }

        // ---- 中央目录 ----
        let centralStart = UInt32(out.count)
        for rec in central {
            out.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])  // PK\1\2
            out.append(contentsOf: le16(20))                  // version made by
            out.append(contentsOf: le16(20))                  // version needed
            out.append(contentsOf: le16(0x0800))              // UTF-8 文件名标志
            out.append(contentsOf: le16(0))                   // 压缩方法
            out.append(contentsOf: le16(rec.dosTime))
            out.append(contentsOf: le16(rec.dosDate))
            out.append(contentsOf: le32(rec.crc))
            out.append(contentsOf: le32(rec.size))
            out.append(contentsOf: le32(rec.size))
            out.append(contentsOf: le16(UInt16(rec.pathBytes.count)))
            out.append(contentsOf: le16(0))                   // extra
            out.append(contentsOf: le16(0))                   // comment
            out.append(contentsOf: le16(0))                   // disk number
            out.append(contentsOf: le16(0))                   // internal attrs
            out.append(contentsOf: le32(0))                   // external attrs
            out.append(contentsOf: le32(rec.offset))
            out.append(contentsOf: rec.pathBytes)
        }

        // ---- 结尾记录 ----
        let centralSize = UInt32(out.count) - centralStart
        out.append(contentsOf: [0x50, 0x4B, 0x05, 0x06])      // PK\5\6
        out.append(contentsOf: le16(0))                       // 本 disk 号
        out.append(contentsOf: le16(0))                       // 中央目录起始 disk
        out.append(contentsOf: le16(UInt16(central.count)))   // 本 disk 条目数
        out.append(contentsOf: le16(UInt16(central.count)))   // 总条目数
        out.append(contentsOf: le32(centralSize))
        out.append(contentsOf: le32(centralStart))
        out.append(contentsOf: le16(0))                       // 注释长度

        // ---- 落盘 ----
        do {
            try out.write(to: URL(fileURLWithPath: destination))
            return nil
        } catch {
            return String(format: L10n.string("写 zip 失败：%@"), "\(error.localizedDescription)")
        }
    }

    // MARK: - 小工具

    static func le16(_ v: UInt16) -> [UInt8] {
        [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)]
    }

    static func le32(_ v: UInt32) -> [UInt8] {
        [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF),
         UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]
    }

    static func dosTimestamp(_ date: Date) -> (time: UInt16, date: UInt16) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? .current
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)

        let year = max(1980, min(2107, c.year ?? 1980))
        let month = max(1, min(12, c.month ?? 1))
        let day = max(1, min(31, c.day ?? 1))
        let hour = max(0, min(23, c.hour ?? 0))
        let minute = max(0, min(59, c.minute ?? 0))
        let second = max(0, min(59, c.second ?? 0))

        // DOS 格式：时间 = hour<<11 | minute<<5 | (second/2)
        let time = UInt16(hour << 11 | minute << 5 | (second / 2))
        // 日期 = (year-1980)<<9 | month<<5 | day
        let dateValue = UInt16((year - 1980) << 9 | month << 5 | day)
        return (time, dateValue)
    }
}

// MARK: - CRC32

/// CRC32（zip 校验用，与 PKZIP 一致的反射多项式 0xEDB88320）。
public enum CRC32 {

    private static let table: [UInt32] = {
        (0..<256).map { n -> UInt32 in
            var c = UInt32(n)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()

    /// 计算 CRC32。
    public static func compute(_ data: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = table[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}
