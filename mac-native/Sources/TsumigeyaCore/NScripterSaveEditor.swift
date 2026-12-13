// NScripter / ONSyuri 全局变量存档（gloval.sav）无损读写与脚本变量别名提取。
// ONScripter `writeVariables(border, range)` 按序写出：4 字节大端 Int32 + 字符串（0x00 表示空，或 0x22...0x22 引号包裹）。
import Foundation

public struct NScripterVariableEntry: Sendable, Equatable, Identifiable {
    public let index: Int
    public var alias: String
    public var numValue: Int32
    public var strValue: String
    /// 保留原始字符串编码形式（nil 表示原为 0x00 空值，非 nil 表示引号包裹）。
    public var hasString: Bool
    public var id: Int { index }
}

public struct NScripterGlobalSave: Sendable, Equatable {
    public let url: URL
    public let border: Int
    public let encoding: ONSRuntime.Encoding
    public var entries: [NScripterVariableEntry]
    /// 末尾数组变量等未改动区域的原始字节，写回时原样附加。
    let trailingBytes: [UInt8]
}

public struct NScripterAliases: Sendable, Equatable {
    public let numAliases: [Int: String]
    public let strAliases: [Int: String]
    public let globalBorder: Int

    public static let empty = NScripterAliases(numAliases: [:], strAliases: [:], globalBorder: 200)
}

public enum NScripterSaveEditor {

    public static func locateGlobalSave(in gameFolder: URL) -> URL? {
        let fm = FileManager.default
        for name in ["gloval.sav", "global.sav", "GLOVAL.SAV", "GLOBAL.SAV"] {
            let url = gameFolder.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path), url.resolvingSymlinksInPath().path == url.path {
                return url
            }
        }
        return nil
    }

    /// 从脚本提取 `numalias`、`stralias` 与 `globalon` / `labellog` 附近的 `intlimit` / border 信息。
    public static func extractAliases(in gameFolder: URL) -> NScripterAliases {
        guard let scriptURL = OfflineScript.locate(in: gameFolder.path),
              let doc = try? OfflineScript.load(scriptURL) else {
            return .empty
        }
        var numAliases: [Int: String] = [:]
        var strAliases: [Int: String] = [:]
        var border = 200

        for row in doc.rows {
            let trimmed = row.line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix(";") { continue }
            let lower = trimmed.lowercased()
            if lower.hasPrefix("numalias ") || lower.hasPrefix("numalias\t") {
                let body = String(trimmed.dropFirst(9))
                let parts = body.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count == 2, let num = Int(parts[1]) {
                    numAliases[num] = parts[0]
                }
            } else if lower.hasPrefix("stralias ") || lower.hasPrefix("stralias\t") {
                let body = String(trimmed.dropFirst(9))
                let parts = body.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count == 2, let num = Int(parts[1]) {
                    strAliases[num] = parts[0]
                }
            } else if lower.hasPrefix("globalon") {
                // 部分脚本写成 `globalon 200` 指定全局起点，默认 200。
                let rest = trimmed.dropFirst(8).trimmingCharacters(in: .whitespaces)
                if let custom = Int(rest), custom >= 0, custom < 4096 {
                    border = custom
                }
            }
        }
        return NScripterAliases(numAliases: numAliases, strAliases: strAliases, globalBorder: border)
    }

    public static func loadGlobalSave(url: URL, aliases: NScripterAliases = .empty, encoding: ONSRuntime.Encoding = .sjis) throws -> NScripterGlobalSave {
        guard url.resolvingSymlinksInPath().path == url.path else {
            throw OfflineError.invalid(L10n.string("存档文件是符号链接，拒绝读取。"))
        }
        let data = try Data(contentsOf: url)
        return try parseGlobalSave(data, url: url, aliases: aliases, encoding: encoding)
    }

    public static func parseGlobalSave(
        _ data: Data,
        url: URL,
        aliases: NScripterAliases = .empty,
        encoding: ONSRuntime.Encoding = .sjis
    ) throws -> NScripterGlobalSave {
        let bytes = Array(data)
        guard bytes.count >= 5 else {
            throw OfflineError.invalid(L10n.string("gloval.sav 文件过短，无法解析。"))
        }

        let border = aliases.globalBorder
        let maxVars = max(4096 - border, 1)
        let strEncoding = encoding.stringEncoding ?? .shiftJIS
        var offset = 0
        var entries: [NScripterVariableEntry] = []
        entries.reserveCapacity(min(maxVars, 3896))

        for step in 0..<maxVars {
            guard offset + 4 < bytes.count else { break }
            let rawNum = (UInt32(bytes[offset]) << 24)
                | (UInt32(bytes[offset + 1]) << 16)
                | (UInt32(bytes[offset + 2]) << 8)
                | UInt32(bytes[offset + 3])
            offset += 4
            let numValue = Int32(bitPattern: rawNum)

            let marker = bytes[offset]
            var strValue = ""
            var hasString = false

            if marker == 0x00 {
                offset += 1
            } else if marker == 0x22 {
                offset += 1
                let start = offset
                while offset < bytes.count && bytes[offset] != 0x22 {
                    offset += 1
                }
                guard offset < bytes.count else {
                    throw OfflineError.invalid(L10n.string("gloval.sav 字符串未闭合，不支持直接编辑此版本存档。"))
                }
                let rawStr = Data(bytes[start..<offset])
                strValue = String(data: rawStr, encoding: strEncoding)
                    ?? String(data: rawStr, encoding: .utf8)
                    ?? String(decoding: rawStr, as: UTF8.self)
                hasString = true
                offset += 1
            } else {
                // 非标准标记（可能为加密/魔改格式或已到达数组尾段）
                if entries.isEmpty {
                    throw OfflineError.invalid(L10n.string("无法识别的 gloval.sav 格式，已中止解析以保护存档。"))
                }
                offset -= 4
                break
            }

            let varIndex = border + step
            let aliasName = aliases.numAliases[varIndex] ?? aliases.strAliases[varIndex] ?? ""
            entries.append(NScripterVariableEntry(
                index: varIndex,
                alias: aliasName,
                numValue: numValue,
                strValue: strValue,
                hasString: hasString
            ))
        }

        guard !entries.isEmpty else {
            throw OfflineError.invalid(L10n.string("未在 gloval.sav 中找到可编辑的全局变量。"))
        }

        let trailing = offset < bytes.count ? Array(bytes[offset...]) : []
        return NScripterGlobalSave(
            url: url,
            border: border,
            encoding: encoding,
            entries: entries,
            trailingBytes: trailing
        )
    }

    public static func serialize(_ save: NScripterGlobalSave) throws -> Data {
        let strEncoding = save.encoding.stringEncoding ?? .shiftJIS
        var out: [UInt8] = []
        out.reserveCapacity(save.entries.count * 5 + save.trailingBytes.count)

        for entry in save.entries {
            let u = UInt32(bitPattern: entry.numValue)
            out.append(UInt8((u >> 24) & 0xFF))
            out.append(UInt8((u >> 16) & 0xFF))
            out.append(UInt8((u >> 8) & 0xFF))
            out.append(UInt8(u & 0xFF))

            if entry.strValue.isEmpty && !entry.hasString {
                out.append(0x00)
            } else if entry.strValue.isEmpty {
                out.append(0x00)
            } else {
                guard !entry.strValue.contains("\"") else {
                    throw OfflineError.invalid(String(format: L10n.string("变量 $%lld 的值不能包含英文双引号。"), Int64(entry.index)))
                }
                let encoded = entry.strValue.data(using: strEncoding) ?? Data(entry.strValue.utf8)
                out.append(0x22)
                out.append(contentsOf: encoded)
                out.append(0x22)
            }
        }
        if !save.trailingBytes.isEmpty {
            out.append(contentsOf: save.trailingBytes)
        }
        return Data(out)
    }

    public static func save(_ save: NScripterGlobalSave, running: Bool) throws {
        guard !running else {
            throw OfflineError.invalid(L10n.string("请先关闭游戏，再修改存档。"))
        }
        let url = save.url
        guard url.resolvingSymlinksInPath().path == url.path else {
            throw OfflineError.invalid(L10n.string("存档文件是符号链接，拒绝写入。"))
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            let bak = Backup.path(for: url)
            guard bak.resolvingSymlinksInPath().path == bak.path else {
                throw OfflineError.invalid(L10n.string("存档备份路径是符号链接，拒绝写入。"))
            }
            if !fm.fileExists(atPath: bak.path) {
                try Data(contentsOf: url).write(to: bak, options: .atomic)
            }
        }
        let bytes = try serialize(save)
        try bytes.write(to: url, options: .atomic)
    }
}
