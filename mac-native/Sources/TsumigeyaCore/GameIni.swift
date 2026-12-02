// mkxp-z 的配置构造与写入。三条实测结论：
// ① mkxp-z 只读 app 包内的 `mkxp.json`，不看 cwd、不看游戏目录 —— 配置必须写到
// `Z-Universal.app/Contents/Game/mkxp.json`，且不传 cwd。
// ② 配置里的路径必须全是 ASCII，否则它的 JSON 读取器编码嗅探失败
// （`Failed to parse mkxp.json: Unknown encoding`）；游戏目录用 `/tmp/tsumigeya-<basename>-<sha1前12>`
// 的符号链接绕开。别写 \uXXXX 转义，那样会直接 crash。
// ③ `Game.ini` 的 `Title=` 是 GBK 时整份 ini 都读不出来，mkxp-z 回落 RGSS1 后报「没有脚本文件」；
// 启动前把 `Title=` 改成纯 ASCII，先备份 `.tsumigeya-bak`，幂等。
// XP 的 RTP 目录名是 `Standard` 不是 `RPGXP`：`RTP.zip` 里只有 `Standard` / `RPGVX` / `RPGVXAce`，
// 错映射会让 XP 永久判「RTP 缺失」且补装修不掉。
import Foundation

// MARK: - Game.ini 解析

/// `Game.ini` 的 ASCII 结构部分。
public struct GameIni: Sendable, Equatable {
    /// 首个非空 RTP 名称，兼容 XP 的 `RTP1=` / `RTP2=` / `RTP3=`。
    public var rtp: String?
    /// `[Game]` 段里是否有 RTP 或 XP 编号 RTP 行，包括空值。
    public var hasRtpLine: Bool
    /// 按 RTP、RTP1、RTP2、RTP3 顺序排列的非空名称。
    public var rtpNames: [String] = []
    /// `Scripts=` 的值（形如 `Data\\Scripts.rvdata2`）。
    public var scripts: String?
    /// `Library=` 的值（形如 `System\\RGSS300.dll`）。
    public var library: String?
    /// `Game.ini` 本身是否存在。
    public var exists: Bool

    public static let empty = GameIni(
        rtp: nil, hasRtpLine: false, scripts: nil, library: nil, exists: false)
}

public enum GameIniReader {

    /// Game.ini 超过这个尺寸就不再解析（正常只有几百字节；防御异常文件）。
    static let maxBytes = 256 * 1024

    /// 读 `Game.ini` 的 ASCII 结构行。只按 latin1 语义读（`String(data:encoding:.isoLatin1)`，单字节、
    /// 任何字节都能解码），绝不用 `Title=`（GBK 会读成乱码），也不试 UTF-8（会让中文标题变成替换字符、甚至解析错行）。
    /// 这里只关心 RTP（含 XP 编号键）、Scripts、Library 这些 ASCII 键。
    public static func read(
        gameDir: String, fileManager: FileManager = .default
    ) -> GameIni {
        let file = (gameDir as NSString).appendingPathComponent("Game.ini")

        guard let attrs = try? fileManager.attributesOfItem(atPath: file),
              let type = attrs[.type] as? FileAttributeType, type == .typeRegular,
              let size = attrs[.size] as? Int, size <= maxBytes,
              let data = fileManager.contents(atPath: file),
              let text = String(data: data, encoding: .isoLatin1) else {
            return .empty
        }

        var result = GameIni(
            rtp: nil, hasRtpLine: false, scripts: nil, library: nil, exists: true)
        var section = ""
        var rtpValues: [String: String] = [:]

        // 必须用 `components(separatedBy: .newlines)`，不能用 `split(separator: "\n")`：CRLF 文件用后者会整份变成 1 行，
        // 因为 Swift 的 String 按字素簇比较，`\r\n` 是一个 Character。后果不报错但极隐蔽 —— section 名永远匹配不上，
        // `RTP=` / `Library=` / `Scripts=` 全读不到，推断出的 rgssVersion 缺失，mkxp-z 自己去猜还能猜对，问题被掩盖。
        let allLines = text.components(separatedBy: .newlines)

        for rawLine in allLines {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            // 先剥 BOM（U+FEFF）：`trimmingCharacters(in: .whitespacesAndNewlines)` 不剥它，带 BOM 会让 `hasPrefix("[")` 失败。
            if line.hasPrefix("\u{FEFF}") {
                line.removeFirst()
                line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            }

            if line.isEmpty { continue }
            if line.hasPrefix(";") || line.hasPrefix("#") { continue }

            if line.hasPrefix("[") {
                var name = line
                name.removeFirst()                       // 去掉 [
                if name.hasSuffix("]") { name.removeLast() }
                section = name.trimmingCharacters(in: .whitespaces).lowercased()
                continue
            }
            guard section == "game" else { continue }

            guard let eq = line.firstIndex(of: "=") else { continue }
            guard eq != line.startIndex else { continue }
            let key = String(line[line.startIndex..<eq])
                .trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(line[line.index(after: eq)...])
                .trimmingCharacters(in: .whitespaces)

            switch key {
            case "rtp", "rtp1", "rtp2", "rtp3":
                result.hasRtpLine = true
                rtpValues[key] = value
            case "scripts":
                result.scripts = value.isEmpty ? nil : value
            case "library":
                result.library = value.isEmpty ? nil : value
            default:
                break
            }
        }
        result.rtpNames = ["rtp", "rtp1", "rtp2", "rtp3"].compactMap { key in
            guard let value = rtpValues[key], !value.isEmpty else { return nil }
            return value
        }
        result.rtp = result.rtpNames.first
        return result
    }
}

// MARK: - RTP 版本映射

public enum RtpTable {

    /// XP 的目录名是 `Standard`，不是 `RPGXP`。错映射会查一个永远不存在的目录，
    /// XP 游戏永久判「RTP 缺失」，而且一键补装也修不掉。
    public static let byRgssVersion: [Int: String] = [
        1: "Standard",
        2: "RPGVX",
        3: "RPGVXace",
    ]

    /// 别名表：`Game.ini` 里 `RTP=` 的写法 → 版本号。与 `byRgssVersion` 分开维护：那张表决定查哪个目录（对外行为），
    /// 这张只决定输入怎么归一化。
    static let aliases: [String: Int] = [
        "standard": 1,
        "rpgxp": 1,      // XP 的另一种常见写法（RTP.zip 里没有这个目录，但要认得）
        "rpgvx": 2,
        "rpgvxace": 3,
    ]

    /// 把 `RTP=` 的写法归一化成真实目录名。真实目录是 `RPGVXace`（小写 a），不少游戏写成 `RPGVXAce`：
    /// macOS 与 Windows 的文件系统大小写不敏感，本机测不出来，Linux 上就会找不到目录。
    /// 规则：忽略大小写匹配已知目录名（含 `RPGXP` → `Standard`），匹配不上原样返回，由调用方判「无法确定」。
    public static func normalizeRtpName(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let version = aliases[trimmed.lowercased()] {
            return byRgssVersion[version]
        }
        return trimmed
    }

    /// 从 RTP 目录名反查 RGSS 版本。
    public static func versionOfRtpName(_ rtpName: String) -> Int? {
        for (version, name) in byRgssVersion where name == rtpName {
            return version
        }
        return nil
    }
}

// MARK: - ASCII 符号链接

public enum AsciiAlias {

    /// 路径里是否有非 ASCII 字符。
    public static func needsAsciiAlias(_ path: String) -> Bool {
        path.unicodeScalars.contains { scalar in
            !scalar.isASCII
        }
    }

    /// 生成 ASCII 别名路径：`/tmp/tsumigeya-<basename>-<sha1前12>`。
    ///
    /// basename 也要先削成 ASCII —— 否则「中文名 + 固定前缀」仍然含非 ASCII。
    public static func aliasPath(for folder: String) -> String {
        let base = (folder as NSString).lastPathComponent
        // 把非 ASCII 字符换成 `_`，再取前 24 个字符，避免路径过长
        let asciiBase = String(base.unicodeScalars.map { $0.isASCII ? Character($0) : "_" }
            .prefix(24))
        let digest = sha1Hex(folder).prefix(12)
        return "/tmp/tsumigeya-\(asciiBase)-\(digest)"
    }

    /// 建（或复用）ASCII 符号链接。
    ///
    /// - Returns: 符号链接路径。建失败时抛错，由调用方决定要不要退回真实路径。
    public static func ensureAlias(
        for folder: String, fileManager: FileManager = .default
    ) throws -> String {
        let alias = aliasPath(for: folder)
        let fm = fileManager

        // 已存在 → 复用（幂等）。但要确认它指向同一个目标。
        if let dest = try? fm.destinationOfSymbolicLink(atPath: alias) {
            if dest == folder { return alias }
            // 指向别处 → 重建
            try? fm.removeItem(atPath: alias)
        }

        try fm.createSymbolicLink(atPath: alias, withDestinationPath: folder)
        return alias
    }

    /// 清理旧的符号链接（启动器退出时可选调用）。不自动清理：mkxp-z 可能还在跑，删掉链接它就读不到游戏了。
    public static func removeAlias(for folder: String, fileManager: FileManager = .default) {
        try? fileManager.removeItem(atPath: aliasPath(for: folder))
    }
}

// MARK: - SHA1

/// 计算 SHA1（十六进制小写）。手写而不引 CryptoKit，只为「路径 → 短哈希」的稳定标识，不涉及安全。
func sha1Hex(_ input: String) -> String {
    var h: (UInt32, UInt32, UInt32, UInt32, UInt32) =
        (0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0)

    var message = Array(input.utf8)
    let originalLength = message.count
    message.append(0x80)
    while (message.count % 64) != 56 { message.append(0) }
    // 长度（bit）大端
    let bitLen = UInt64(originalLength) * 8
    for i in (0..<8).reversed() {
        message.append(UInt8((bitLen >> UInt64(i * 8)) & 0xFF))
    }

    func rotl(_ v: UInt32, _ n: UInt32) -> UInt32 {
        (v << n) | (v >> (32 - n))
    }

    for chunk in stride(from: 0, to: message.count, by: 64) {
        var w = [UInt32](repeating: 0, count: 80)
        for i in 0..<16 {
            let base = chunk + i * 4
            w[i] = UInt32(message[base]) << 24
                | UInt32(message[base + 1]) << 16
                | UInt32(message[base + 2]) << 8
                | UInt32(message[base + 3])
        }
        for i in 16..<80 {
            w[i] = rotl(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1)
        }

        var (a, b, c, d, e) = h
        for i in 0..<80 {
            let f: UInt32
            let k: UInt32
            switch i {
            case 0..<20: f = (b & c) | (~b & d); k = 0x5A827999
            case 20..<40: f = b ^ c ^ d; k = 0x6ED9EBA1
            case 40..<60: f = (b & c) | (b & d) | (c & d); k = 0x8F1BBCDC
            default: f = b ^ c ^ d; k = 0xCA62C1D6
            }
            let temp = rotl(a, 5) &+ f &+ e &+ k &+ w[i]
            e = d; d = c; c = rotl(b, 30); b = a; a = temp
        }
        h.0 = h.0 &+ a; h.1 = h.1 &+ b; h.2 = h.2 &+ c
        h.3 = h.3 &+ d; h.4 = h.4 &+ e
    }

    return String(format: "%08x%08x%08x%08x%08x", h.0, h.1, h.2, h.3, h.4)
}
