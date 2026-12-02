// 存档导出包的格式与导出判据（纯数据 + 纯判据）。
// 导出打整个存档目录，不按槽位或扩展名白名单收窄：`lastsave.autobak` / `sync_data.rpgsave`
// 这类游戏插件写入的文件也是存档，收窄会让用户换机后悄悄少东西。
// 运行中禁止导出：游戏正在写存档时读出的是半截文件（头对尾缺），导入后报存档损坏且不会自愈。
// 点开头文件按系统噪音跳过：`._file1.rpgsave` 是 AppleDouble 元数据镜像，跨机无用，
// 还会命中槽判据变成幽灵存档。
// 导入侧顺序固定：先校验 sha256 → 再备份 → 才写；已有 `.tsumigeya-bak` 不覆盖，
// 否则第二次导入会把真存档覆盖成旧备份。
import Foundation

// MARK: - 包内清单

/// 导出包里 `manifest.json` 的内容。
public struct SaveManifest: Sendable, Equatable {
    /// 游戏标题（用户库里的，不是 DLsite 的）。
    public var gameTitle: String
    /// 引擎模块名（nwjs / mkxpz / easyrpg / renpy）。
    public var engine: String
    /// 布局类别（`nwjs-mv` / `nwjs-mz` / `rgss-data` / ...）。
    public var layout: String
    /// 导出时刻（ISO 8601）。
    public var exportedAt: String
    /// 打包进去的每一个文件（含槽、配置、插件文件）。
    /// `name` 是包内相对 `saves/` 的文件名，`sha256` 是小写十六进制 64 位。
    /// 存档目录是平铺的，不收子目录：遇到子目录整体跳过并在结果里报出来，不悄悄少带一个。
    public var files: [FileEntry]

    public struct FileEntry: Sendable, Equatable {
        public let name: String
        public let sha256: String

        public init(name: String, sha256: String) {
            self.name = name
            self.sha256 = sha256
        }
    }

    public init(
        gameTitle: String, engine: String, layout: String,
        exportedAt: String, files: [FileEntry]
    ) {
        self.gameTitle = gameTitle
        self.engine = engine
        self.layout = layout
        self.exportedAt = exportedAt
        self.files = files
    }
}

// MARK: - 常量

public enum SaveArchive {
    /// manifest 的格式版本（将来改结构时用它分辨旧包）。
    public static let manifestVersion = 1

    /// 包内 manifest 的路径（固定）。
    public static let manifestPath = "manifest.json"

    /// 包内存档目录的路径前缀（固定）。
    public static let filesPrefix = "saves/"

    /// 导出包的扩展名（`.zip`，mac 上双击就能看内容）。
    public static let archiveExt = ".zip"

    /// 备份后缀。定义在 `Backup.suffix`，这里只留别名给既有调用点。
    public static var backupSuffix: String { Backup.suffix }

    /// 一份文件名是否是我们自己写的备份（新旧后缀都认）。
    public static func isBackupName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasSuffix(Backup.suffix) || lower.hasSuffix(Backup.legacySuffix)
    }
}

// MARK: - 导出阻断

/// 能不能导出。
public enum ExportBlock: Sendable, Equatable {
    /// 游戏正在运行：导出的包可能是半截文件，换机会丢档。
    case running
    /// 找不到存档位置（什么都没打包）。
    case noLocation
    /// 位置找到了但目录里一个文件都没有（还没存过档）。
    case empty

    /// 给用户看的说明。三条必须分开说，它们要用户做的事不同：`running` 去关游戏、
    /// `noLocation` 去查引擎或目录、`empty` 先玩到存档点；混成一句「不能导出」用户不知道下一步。
    public var message: String {
        switch self {
        case .running:
            return L10n.string("游戏正在运行，请先关掉游戏再导出。")
                + L10n.string("运行中的存档可能正在写，导出的包会是**半截文件** —— ")
                + L10n.string("带着它换机会丢档。")
        case .noLocation:
            return L10n.string("找不到这个游戏的存档目录。可能是引擎的存档位置还没实现，")
                + L10n.string("或者游戏目录结构不常见。")
        case .empty:
            return L10n.string("这个游戏的存档目录是空的 —— 先去游戏里存一次档，再回来导出。")
        }
    }
}

// MARK: - 阻断判据

public enum SaveExportPolicy {

    /// 能不能导出（运行中一律禁止）。
    /// 判定顺序：先判运行，再判位置。反过来会让正在跑的游戏显示「找不到存档」，用户去查目录，
    /// 而真正的问题是没关游戏。
    @discardableResult
    public static func blocked(
        running: Bool, hasLocation: Bool, empty: Bool
    ) -> ExportBlock? {
        if running { return .running }
        if !hasLocation { return .noLocation }
        if empty { return .empty }
        return nil
    }

    /// 这个文件名是不是系统噪音（不该打进导出包）：判据只排除点开头，不按扩展名收窄。
    public static func isNoiseFile(_ name: String) -> Bool {
        name.hasPrefix(".")
    }
}

// MARK: - 文件名清洗

public enum SaveArchiveName {

    /// 把游戏标题洗成文件系统安全的片段（每条规则都有单测）：
    /// 非法字符 `/ \ : * ? " < > |` → `_`；控制字符去掉；首尾空白与点去掉；
    /// 空白 → `-`（包名常被贴进命令行）；截断到 60 个字符；洗空了回落 `game`。
    /// 刻意保留中文：游戏名多为中文，转拼音反而认不出来，UTF-8 文件名在 mac / Windows 都可用。
    public static func safePart(_ title: String?) -> String {
        guard let title, !title.isEmpty else { return "game" }

        // ① 非法字符 → 下划线；② 控制字符去掉
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|")
        var buffer = ""
        for scalar in title.unicodeScalars {
            if illegal.contains(scalar) {
                buffer.append("_")
            } else if scalar.value >= 0x20 && scalar.value != 0x7F {
                // 保留可打印字符（控制字符直接丢掉）
                buffer.unicodeScalars.append(scalar)
            }
            // 控制字符 → 什么都不加（等价于去掉）
        }
        var cleaned = buffer

        // ③ 空白 → 连字符。用正则而非 `components(separatedBy: .whitespaces)`：
        // 后者会把连续空白拆成多个空串，重组还要再处理。
        cleaned = cleaned.replacingOccurrences(
            of: "\\s+", with: "-", options: .regularExpression)

        // ④ 首尾的点与连字符去掉
        cleaned = cleaned.trimmingCharacters(
            in: CharacterSet(charactersIn: ".-").union(.whitespaces))

        // ⑤ 过长截断（按字符不是字节，中文一个字算一个）
        if cleaned.count > 60 {
            cleaned = String(cleaned.prefix(60))
        }

        // ⑥ 洗空了 → 兜底
        return cleaned.isEmpty ? "game" : cleaned
    }

    /// 生成导出包的文件名（`<标题>-<时间戳>.zip`）。
    public static func archiveFileName(title: String?, at date: Date) -> String {
        "\(safePart(title))-\(timestamp(date))\(SaveArchive.archiveExt)"
    }

    /// 时间戳（`20261106-0755` 这种，文件名安全且按名字排序就是按时间）。
    public static func timestamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyyMMdd-HHmm"
        return f.string(from: date)
    }
}

// MARK: - manifest 解析（导入端）

public enum SaveManifestParser {

    /// 解析 `manifest.json` 的原文。`nil` = 不是我们的包（或缺字段）。
    /// 判据必须严格：调用方按「拒绝」处理，不猜缺了什么再补，猜错就是拿用户存档冒险。
    /// 导出端与导入端共用这一份结构，分成两处写会漂移成「自己导出的包自己拒收」。
    public static func parse(_ raw: JSONValue?) -> SaveManifest? {
        guard let obj = raw?.objectValue else { return nil }

        guard let title = obj["gameTitle"]?.stringValue, !title.isEmpty else { return nil }
        guard let engine = obj["engine"]?.stringValue, !engine.isEmpty else { return nil }
        guard let layout = obj["layout"]?.stringValue else { return nil }
        guard let exportedAt = obj["exportedAt"]?.stringValue else { return nil }
        guard let filesRaw = obj["files"]?.arrayValue else { return nil }

        var files: [SaveManifest.FileEntry] = []
        var names = Set<String>()
        for entry in filesRaw {
            guard let item = entry.objectValue else { return nil }
            guard let name = item["name"]?.stringValue, isSafeFileName(name) else { return nil }
            // macOS 常用大小写不敏感文件系统，大小写别名也会覆盖同一个目标。
            guard names.insert(name.lowercased()).inserted else { return nil }
            guard let sha = item["sha256"]?.stringValue, isSha256Hex(sha) else { return nil }
            files.append(SaveManifest.FileEntry(name: name, sha256: sha))
        }

        return SaveManifest(
            gameTitle: title, engine: engine, layout: layout,
            exportedAt: exportedAt, files: files)
    }

    /// 导出格式是 saves/ 下的平铺文件；清单不能借路径或保留名称覆盖目录外文件、备份或清单。
    static func isSafeFileName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return !name.isEmpty
            && !name.hasPrefix(".")
            && !name.contains("/")
            && !name.contains("\\")
            && !name.contains(":")
            && !name.unicodeScalars.contains(where: { $0.value == 0 })
            && lower != SaveArchive.manifestPath.lowercased()
            && !SaveArchive.isBackupName(name)
    }

    /// sha256 文本的形状（小写十六进制 64 位）。必须校验形状，否则 `aaa` 也能「匹配」，
    /// 这道防线等于不存在。
    public static func isSha256Hex(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            (0x30...0x39).contains(scalar.value)      // 0-9
                || (0x61...0x66).contains(scalar.value) // a-f（小写）
        }
    }

    /// manifest 转成 JSON（导出端写）。
    public static func encode(_ manifest: SaveManifest) -> JSONValue {
        .object([
            "gameTitle": .string(manifest.gameTitle),
            "engine": .string(manifest.engine),
            "layout": .string(manifest.layout),
            "exportedAt": .string(manifest.exportedAt),
            "files": .array(manifest.files.map { entry in
                .object(["name": .string(entry.name), "sha256": .string(entry.sha256)])
            }),
        ])
    }
}
