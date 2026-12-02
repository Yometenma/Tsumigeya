// 存档位置探测（纯函数，唯一入口）。
// 绝不按「哪个目录有 .rpgsave」判位置：作者打包时塞进去的残留档会让界面显示别人的旧档，
// 而用户自己存的那些一个都看不到 —— 比空列表坏得多。
// 正确判据是 NW.js 的 `StorageManager.localFileDirectoryPath()`，即
// `dirname(process.mainModule.filename) + '/save'`，所以读 `package.json` 的 `main`，不看目录内容。
import Foundation

// MARK: - 目录快照

/// 一个目录的静态快照（探测前由 IO 层产出）。用快照而不是让纯函数读盘：
/// 纯函数才能单测「布局 A 该指向哪」，不用真建一堆目录。
public struct DirSnapshot: Sendable, Equatable {
    public let path: String
    public let entries: [String]

    public init(path: String, entries: [String]) {
        self.path = path
        self.entries = entries
    }
}

// MARK: - 位置

/// 存档位置。
public struct SaveLocation: Sendable, Equatable {
    /// 目录绝对路径。
    public let dir: String

    public init(dir: String) {
        self.dir = dir
    }
}

// MARK: - 探测

public enum SaveLocate {

    /// 探测存档位置。
    ///
    /// 探测存档位置。`packageMain` 只有 nwjs 用得到；`gameRoot` 用于目标目录还不存在时拼出完整路径。
    /// 返回 nil 表示「不知道在哪」，与「还没存过档」是两件事。
    public static func detect(
        engine: String,
        wwwSave: DirSnapshot? = nil,
        gameSave: DirSnapshot? = nil,
        dataDir: DirSnapshot? = nil,
        saveDir: DirSnapshot? = nil,
        root: DirSnapshot? = nil,
        external: DirSnapshot? = nil,
        packageMain: String? = nil,
        gameRoot: String? = nil
    ) -> SaveLocation? {
        switch engine {
        case "nwjs":
            // 传 `gameRoot`：目标目录可能还不存在（用户没存过档），那时也要拼出完整绝对路径。
            return detectNwjs(
                wwwSave: wwwSave, gameSave: gameSave,
                packageMain: packageMain, gameRoot: gameRoot)
        case "mkxpz":
            return detectRgss(
                root: root, data: dataDir, saveDir: saveDir, gameRoot: gameRoot)
        case "easyrpg":
            return detectEasyrpg(saveDir)
        case "renpy":
            return detectRenpy(external)

        // 这两个引擎故意返回 nil：存档位置没在真机上实测过，而猜错的代价比「不知道」大得多
        // （UI 显示 unknown 用户会去排障；猜错则是看到别人的残留档，以为自己的档丢了）。
        // 业界惯例是 `<游戏>/savedata/`（吉里吉里）与 `<游戏>/save/`（Tyrano），未经实测不写进来。
        case "tyrano", "kirikiri":
            return nil

        default:
            return nil
        }
    }

    // MARK: - nwjs

    /// NW.js（MV / MZ）的存档位置。判据是 `package.json` 的 `main`：`www/` 开头 → `<游戏>/www/save`，
    /// 根上 `index.html` → `<游戏>/save`；读不到 `main` 时才退回「哪个目录存在就用哪个」的启发式，
    /// 因为读不到说明这个包不规范，而能读到就必须听它的。
    private static func detectNwjs(
        wwwSave: DirSnapshot?, gameSave: DirSnapshot?,
        packageMain: String?, gameRoot: String?
    ) -> SaveLocation? {
        // ① main 在 www/ 下 → www/save
        if let main = packageMain, !main.isEmpty {
            let normalized = main.replacingOccurrences(of: "\\", with: "/")
            let inWww = normalized.hasPrefix("www/") || normalized.hasPrefix("./www/")
            if inWww {
                // 即使 `www/save` 还不存在也要指向它：那是「还没存过档」（empty），不是「不知道在哪」（unknown）。
                // 但路径必须是完整绝对路径 —— 返回字面量 `"www/save"` 会让「在访达中显示」指向未知位置。
                // 有快照就用快照，没有就用 `gameRoot` 拼出来。
                let dir = wwwSave?.path
                    ?? gameRoot.map { ($0 as NSString).appendingPathComponent("www/save") }
                guard let dir else { return nil }
                return SaveLocation(dir: dir)
            }
            // main 在根 → save/
            let dir = gameSave?.path
                ?? gameRoot.map { ($0 as NSString).appendingPathComponent("save") }
            guard let dir else { return nil }
            return SaveLocation(dir: dir)
        }

        if let wwwSave, !wwwSave.entries.isEmpty { return SaveLocation(dir: wwwSave.path) }
        if let gameSave, !gameSave.entries.isEmpty { return SaveLocation(dir: gameSave.path) }
        return nil
    }

    // MARK: - mkxpz（RGSS）

    /// mkxp-z（XP / VX / VX Ace）的存档位置。按约定枚举三条：`Data/Save*`、根目录 `Save*`、`Save/` 子目录。
    /// 三条都要查，不同游戏的打包习惯不同；三个都没有时返回 nil，不猜 —— 指向一个可能永远不会被创建的目录，
    /// 用户点「在访达中显示」找不到东西，比 unknown 更困惑。
    private static func detectRgss(
        root: DirSnapshot?, data: DirSnapshot?, saveDir: DirSnapshot?,
        gameRoot: String?
    ) -> SaveLocation? {
        // ① Data 里有存档文件
        if let data, data.entries.contains(where: { isSaveFile($0) }) {
            return SaveLocation(dir: data.path)
        }
        // ② 根目录有存档文件
        if let root, root.entries.contains(where: { isSaveFile($0) }) {
            return SaveLocation(dir: root.path)
        }
        // ③ Save/ 子目录（存在就用，哪怕空 —— 那是「还没存档」）
        if let saveDir { return SaveLocation(dir: saveDir.path) }

        // ④ 都没有 → nil（见上）
        _ = gameRoot
        return nil
    }

    /// 是不是 RGSS 的存档文件。
    ///
    /// 判据：`Save<N>.rvdata2`（VX Ace）/ `Save<N>.rvdata`（VX）/ `Save<N>.rxdata`（XP）
    /// 以及不带数字的文件（有些游戏直接叫 `Save.rvdata2`）。
    private static func isSaveFile(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard lower.hasPrefix("save") else { return false }
        return lower.hasSuffix(".rvdata2") || lower.hasSuffix(".rvdata")
            || lower.hasSuffix(".rxdata")
    }

    // MARK: - easyrpg

    /// EasyRPG（RPG Maker 2000 / 2003）的存档位置。
    ///
    /// 约定：`<游戏>/Save/`（大写 S）。
    private static func detectEasyrpg(_ saveDir: DirSnapshot?) -> SaveLocation? {
        guard let saveDir else { return nil }
        return SaveLocation(dir: saveDir.path)
    }

    // MARK: - renpy

    /// Ren'Py 的存档不在游戏目录里，在 `~/Library/RenPy/<游戏名>/`（它的默认 `savedir` 行为）。
    /// 外部目录存在就用，不存在返回 nil，不猜。
    private static func detectRenpy(_ external: DirSnapshot?) -> SaveLocation? {
        guard let external else { return nil }
        return SaveLocation(dir: external.path)
    }
}

// MARK: - 条目分类

public enum SaveEntries {

    /// 把一个目录的条目分成存档槽与配置文件两类。先判 config 再判 slot：槽判据是「任意 `.rpgsave` 但排除配置名」，
    /// 顺序写反不会报错，只会让 `config.rpgsave` 混进存档列表被当成第 0 号档。
    /// 点开头的系统噪音一律跳过：`._file1.rpgsave` 是 AppleDouble 元数据镜像，会命中槽判据变成幽灵存档。
    public static func classify(
        entries: [String],
        engine: String
    ) -> (slots: [String], configs: [String]) {
        let (slotPattern, configPattern) = patterns(for: engine)
        var slots: [String] = []
        var configs: [String] = []

        for name in entries {
            // 点开头一律跳过。
            if name.hasPrefix(".") { continue }
            // ② 先判 config
            if configPattern(name) {
                configs.append(name)
            } else if slotPattern(name) {
                slots.append(name)
            }
            // 都不匹配 → 忽略（不是存档数据）
        }

        // 按文件名自然排序（`file1` / `file2` / `file10` 按数字，不是字典序）
        return (slots.sorted(by: naturalCompare), configs.sorted(by: naturalCompare))
    }

    /// 各引擎的槽 / 配置判据。
    private static func patterns(
        for engine: String
    ) -> (slot: (String) -> Bool, config: (String) -> Bool) {
        switch engine {
        case "nwjs":
            // MV/MZ 的存档：`file<N>.rpgsave`；配置：`config.rpgsave` / `global.rpgsave`
            return (
                slot: { name in
                    let lower = name.lowercased()
                    return lower.hasSuffix(".rpgsave") && !lower.hasPrefix("config")
                        && !lower.hasPrefix("global")
                },
                config: { name in
                    let lower = name.lowercased()
                    return lower.hasSuffix(".rpgsave")
                        && (lower.hasPrefix("config") || lower.hasPrefix("global"))
                }
            )
        case "mkxpz":
            // RGSS 三种扩展名
            return (
                slot: { SaveLocate.isSaveFilePublic($0) },
                config: { name in
                    let lower = name.lowercased()
                    return lower.hasSuffix(".ini") || lower.hasSuffix(".dat")
                }
            )
        default:
            return (slot: { _ in false }, config: { _ in false })
        }
    }

    /// 自然排序：把数字段当数字比。字符串排序会把 `file10` 排在 `file2` 前面。
    public static func naturalCompare(_ a: String, _ b: String) -> Bool {
        let ta = tokenize(a)
        let tb = tokenize(b)
        for i in 0..<min(ta.count, tb.count) {
            switch (ta[i], tb[i]) {
            case (.number(let x), .number(let y)):
                if x != y { return x < y }
            case (.text(let x), .text(let y)):
                if x != y { return x < y }
            case (.number, .text):
                // 数字排在文本前（`file2` 在 `fileA` 前）
                return true
            case (.text, .number):
                return false
            }
        }
        return ta.count < tb.count
    }

    private enum Token: Equatable {
        case number(Int)
        case text(String)
    }

    private static func tokenize(_ s: String) -> [Token] {
        var out: [Token] = []
        var buf = ""
        var isDigit = false
        for ch in s.lowercased() {
            let d = ch.isNumber
            if d != isDigit, !buf.isEmpty {
                out.append(d ? .text(buf) : .number(Int(buf) ?? 0))
                buf = ""
            }
            isDigit = d
            buf.append(ch)
        }
        if !buf.isEmpty {
            out.append(isDigit ? .number(Int(buf) ?? 0) : .text(buf))
        }
        return out
    }
}

extension SaveLocate {
    /// 供 `SaveEntries` 调用的公开版本（同一个判据，别写两份）。
    public static func isSaveFilePublic(_ name: String) -> Bool {
        isSaveFile(name)
    }
}
