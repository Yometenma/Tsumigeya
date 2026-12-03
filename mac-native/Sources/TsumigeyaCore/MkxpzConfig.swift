// mkxp.json 的构造与写入。
//
// 三个处置的顺序不能错：
// ① 先修 `Game.ini` 的 Title —— 不改则 mkxp-z 读不出 ini，回落 RGSS 1
// ② 再建 ASCII 符号链接 —— 路径含非 ASCII 字节会崩
// ③ 最后写配置到 app 包内 `Contents/Game`（不是游戏目录，不是 cwd）
//
// 顺序反了：先写配置会让 gameFolder 停在中文路径（`Unknown encoding`），
// 或 ini 读失败使配置失效。
import Foundation

/// mkxp.json 的形态。
///
/// 用 `[String: JSONValue]` 而非强类型 struct：`gameArgs` 的形状由 manifest 决定，
/// 且策略是原样透传，只自算 gameFolder / RTP / rgssVersion 三项。
public typealias MkxpConfig = [String: JSONValue]

public enum MkxpzConfig {

    /// 构造配置。
    ///
    /// - Parameter folder: 已解析成 ASCII 的游戏目录（调用方负责，见 `prepare`）
    public static func build(
        context ctx: LaunchContext,
        folder: String,
        rgssVersion: Int?,
        rtpDirs: [String],
        homedir: String = FileManager.default.homeDirectoryForCurrentUser.path
    ) -> MkxpConfig {
        var config: MkxpConfig = [:]
        config["gameFolder"] = .string(folder)

        if !rtpDirs.isEmpty {
            config["RTP"] = .array(rtpDirs.map { .string($0) })
        }
        if let rgssVersion {
            config["rgssVersion"] = .int(rgssVersion)
        }

        // 其余参数原样透传（转成 mkxp.json 认的类型）。
        // rgssVersion 与 RTP 跳过，上面已算出。
        for (key, value) in ctx.gameArgs
            where key != "rgssVersion" && key != "RTP" {
            config[key] = value
        }

        // ANGLE 的 OpenGL 后端在 macOS 上不按交换间隔限帧，同时开启 syncToRefreshrate
        // 会关闭内置 FPSLimiter 导致数千帧异常倍速，因此在非 Metal 下强制关闭。
        if config["preferMetalRenderer"]?.boolValue == false,
           config["syncToRefreshrate"]?.boolValue == true {
            config["syncToRefreshrate"] = .bool(false)
        }
        return config
    }

    /// 写配置。
    ///
    /// 4 空格缩进，与 mkxp-z 示例配置一致；这个文件供用户手改，可读性有意义。
    public static func write(_ config: MkxpConfig, to file: String) -> String? {
        let dir = (file as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(
                atPath: dir, withIntermediateDirectories: true)
        } catch {
            return String(format: L10n.string("建目录失败: %@"), "\(error.localizedDescription)")
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
        guard let data = try? encoder.encode(config) else {
            return L10n.string("序列化失败")
        }
        // 4 空格缩进：JSONEncoder 的 prettyPrinted 用的是 2 空格，
        // 这里替换成 4（与 mkxp-z 示例一致）。
        var text = String(data: data, encoding: .utf8) ?? "{}"
        text = text.replacingOccurrences(of: "\n  ", with: "\n    ")
        text = text.replacingOccurrences(of: "\n    \"", with: "\n    \"")
        // 递归缩进（每层 2→4）
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        for (i, line) in lines.enumerated() {
            let leading = line.prefix { $0 == " " }.count
            if leading > 0 {
                lines[i] = String(repeating: " ", count: leading * 2) + line.dropFirst(leading)
            }
        }
        text = lines.joined(separator: "\n")

        do {
            try text.write(toFile: file, atomically: true, encoding: .utf8)
            return nil
        } catch {
            return String(format: L10n.string("写入失败: %@"), "\(error.localizedDescription)")
        }
    }

    // MARK: - RTP 解析

    /// RTP 决策结果。
    public struct RtpDecision: Sendable {
        public let rtpDirs: [String]
        public let rgssVersion: Int?
        /// 从哪里推出来的（`gameArgs` / `gameIni` / `none`）—— 排障用。
        public let source: String
    }

    /// 决定用哪个 RTP 目录、哪个 RGSS 版本。
    ///
    /// 三级优先级：
    ///   ① `gameArgs.rgssVersion` 显式给了有效值（1/2/3）→ 直接用它
    ///   ② 否则读 `Game.ini` 的 `RTP=` → 归一化成真实目录名 → 反查版本
    ///   ③ 都没有 → 不填（让 mkxp-z 自己判断）
    public static func resolveRtp(
        context ctx: LaunchContext,
        fileManager: FileManager = .default
    ) -> RtpDecision {
        // ① 显式版本
        let explicit: Int?
        if let raw = ctx.gameArgs["rgssVersion"]?.intValue,
           raw == 1 || raw == 2 || raw == 3 {
            explicit = raw
        } else if let raw = ctx.gameArgs["rgssVersion"]?.stringValue,
                  let n = Int(raw.trimmingCharacters(in: .whitespaces)),
                  n == 1 || n == 2 || n == 3 {
            explicit = n
        } else {
            explicit = nil
        }

        // 用户显式给的 RTP 路径优先
        let userRtp: [String] = (ctx.gameArgs["RTP"]?.arrayValue ?? [])
            .compactMap { $0.stringValue }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        if let version = explicit, let name = RtpTable.byRgssVersion[version] {
            let dirs = userRtp.isEmpty
                ? [BinaryPaths.mkxpzRtpDir(dataDir: ctx.dataDir, rtpName: name)]
                : userRtp
            return RtpDecision(rtpDirs: dirs, rgssVersion: version, source: "gameArgs")
        }

        // ② 从 Game.ini 推
        let ini = GameIniReader.read(gameDir: ctx.folder, fileManager: fileManager)
        // Library= 里能直接看出版本（System\RGSS300.dll → 3）
        var versionFromLibrary: Int?
        if let lib = ini.library?.lowercased() {
            if lib.contains("rgss3") || lib.contains("rgss300") {
                versionFromLibrary = 3
            } else if lib.contains("rgss2") || lib.contains("rgss200") {
                versionFromLibrary = 2
            } else if lib.contains("rgss1") || lib.contains("rgss10") {
                versionFromLibrary = 1
            }
        }

        // 从 `RTP=` 只能得到目录名，`rgssVersion` 要靠 `Library=` 才拿得到，
        // 但目录名本身已确定版本（`RPGVXace` 必是 3），所以这里反查一次。
        // 不反查会让 rgssVersion 落到 0，mkxp-z 需自行试运行时。
        // XP 使用编号 RTP 键；所有非空路径都必须保留，否则已安装素材仍会缺失。
        var rtpNames: [String] = []
        for name in ini.rtpNames.compactMap(RtpTable.normalizeRtpName) where !rtpNames.contains(name) {
            rtpNames.append(name)
        }
        let versionFromRtp = rtpNames.compactMap(RtpTable.versionOfRtpName).first
        let version = versionFromLibrary ?? versionFromRtp

        let dirs: [String]
        if !userRtp.isEmpty {
            dirs = userRtp
        } else {
            dirs = rtpNames.map { BinaryPaths.mkxpzRtpDir(dataDir: ctx.dataDir, rtpName: $0) }
        }

        return RtpDecision(
            rtpDirs: dirs, rgssVersion: version,
            source: version != nil ? "gameIni" : "none")
    }

    // MARK: - Game.ini 的 Title 处置

    /// 把 `Game.ini` 的 `Title=` 改成纯 ASCII（先备份，幂等）。
    ///
    /// 非 ASCII Title 会让 mkxp-z 报 `Could not determine encoding of Game.Title`，
    /// 整份 ini 读不出来 → 回落 RGSS 1 → 找不到 `Scripts.rxdata`。
    /// `Title` 仅用于显示，不参与启动逻辑，改写安全。
    public static func sanitizeGameIniTitle(
        gameDir: String, fileManager: FileManager = .default
    ) -> String? {
        let file = (gameDir as NSString).appendingPathComponent("Game.ini")
        let backup = Backup.path(for: file)

        guard let data = fileManager.contents(atPath: file),
              let text = String(data: data, encoding: .isoLatin1) else {
            return nil   // 没有 Game.ini（MZ 之类）—— 正常，不是错误
        }

        // 找出 `Title=` 那一行是否含非 ASCII。
        //
        // 必须用 `components(separatedBy: .newlines)`：CRLF 文件用 `split(separator: "\n")`
        // 会把整份文件当成一行。
        var lines = text.components(separatedBy: .newlines)
        var needsFix = false
        var titleIndex: Int?
        var section = ""

        for (i, rawLine) in lines.enumerated() {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            // 剥 BOM（trimmingCharacters 不剥它）
            if line.hasPrefix("\u{FEFF}") {
                line.removeFirst()
                line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if line.hasPrefix("[") {
                var name = line
                name.removeFirst()
                if name.hasSuffix("]") { name.removeLast() }
                section = name.trimmingCharacters(in: .whitespaces).lowercased()
                continue
            }
            guard section == "game" else { continue }
            guard line.lowercased().hasPrefix("title=") else { continue }

            titleIndex = i
            let value = line.dropFirst("title=".count)
            if value.unicodeScalars.contains(where: { !$0.isASCII }) {
                needsFix = true
            }
            break
        }

        guard needsFix, let idx = titleIndex else { return nil }

        // 备份（幂等：已有备份不覆盖）。
        // 第二次启动再覆盖备份，备份里就是已改过的版本，原件永久丢失。
        if !fileManager.fileExists(atPath: backup) {
            do {
                try fileManager.copyItem(atPath: file, toPath: backup)
            } catch {
                // 备份失败 → 不改。没有回退点的修改风险高于收益。
                return String(format: L10n.string("备份失败，跳过 Title 修正: %@"), "\(error.localizedDescription)")
            }
        }

        // 保留缩进样式（有些 game.ini 用 tab）
        let original = lines[idx]
        let prefix = original.prefix { $0 == " " || $0 == "\t" }
        lines[idx] = "\(prefix)Title=Tsumigeya"
        let updated = lines.joined(separator: "\n")

        do {
            try updated.write(toFile: file, atomically: true, encoding: .isoLatin1)
            return nil
        } catch {
            return String(format: L10n.string("写回 Game.ini 失败: %@"), "\(error.localizedDescription)")
        }
    }
}
