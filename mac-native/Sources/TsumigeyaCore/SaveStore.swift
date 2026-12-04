// 存档的 IO 层：探测、列出、导出、导入。
//
// 导出打整个存档目录，不是只打槽：`www/save/` 里由插件写下的
// `lastsave.autobak` / `sync_data.rpgsave` 也是存档数据，漏掉会让换机后的存档不完整。
//
// 运行中禁止导出/导入：存档可能正在写，导出得到的是头对尾缺的半截文件。
//
// 导入顺序：校验 sha256 → 备份 → 才写；先写而中途失败会留下既不能玩也不能回退的
// 半新半旧状态。备份幂等，已有 `.tsumigeya-bak` 不覆盖，否则第二次导入会把真存档
// 盖成导入后的版本。
import Foundation

public enum SaveIOError: Error, Sendable, Equatable {
    case saveDirMissing(path: String)
    case notADirectory(path: String)
    case exportBlocked(reason: String)
    case archiveMissing(path: String)
    case invalidArchive(reason: String)
    case checksumMismatch(file: String)
    case writeFailed(file: String, reason: String)
    case cancelled

    public var message: String {
        switch self {
        case .saveDirMissing(let p): return String(format: L10n.string("找不到存档目录：%@"), "\(p)")
        case .notADirectory(let p): return String(format: L10n.string("这不是一个目录：%@"), "\(p)")
        case .exportBlocked(let r): return r
        case .archiveMissing(let p): return String(format: L10n.string("找不到存档包：%@"), "\(p)")
        case .invalidArchive(let r): return String(format: L10n.string("存档包格式不对：%@"), "\(r)")
        case .checksumMismatch(let f): return String(format: L10n.string("文件校验失败（内容与清单不符）：%@"), "\(f)")
        case .writeFailed(let f, let r): return String(format: L10n.string("写 %@ 失败：%@"), "\(f)", "\(r)")
        case .cancelled: return L10n.string("操作已取消")
        }
    }
}

// MARK: - 存档列表

/// 一个存档条目。
public struct SaveItem: Sendable, Equatable, Identifiable {
    public var id: String { name }
    public let name: String
    /// 字节数（`nil` = stat 失败）。
    public let size: Int64?
    /// 修改时间（`nil` = 读不到）。
    public let modified: Date?
    /// 是配置而不是存档槽。
    public let isConfig: Bool

    public init(name: String, size: Int64?, modified: Date?, isConfig: Bool) {
        self.name = name
        self.size = size
        self.modified = modified
        self.isConfig = isConfig
    }

    /// 面向玩家的友好展示名称（如「存档 1」「自动存档」「游戏系统设置」），无法识别时保留原文件名。
    public var displayTitle: String {
        SaveDisplayFormatter.title(for: name, isConfig: isConfig)
    }

    /// 如果文件名能解析出明确的存档槽编号（>= 1），返回编号用于左侧徽章展示。
    public var slotNumber: Int? {
        SaveDisplayFormatter.slotNumber(for: name)
    }
}

/// 将底层存档文件名转为玩家可读的名称与编号，原始文件名仍可在界面副标查看。
public enum SaveDisplayFormatter {

    public static func title(for fileName: String, isConfig: Bool) -> String {
        let lower = fileName.lowercased()
        let stem = (fileName as NSString).deletingPathExtension
        let stemLower = stem.lowercased()

        if lower == "global.rpgsave" || stemLower == "global" {
            return L10n.string("全局进度与画廊")
        }
        if lower == "config.rpgsave" || stemLower == "config" {
            return L10n.string("游戏系统设置")
        }
        if lower == "file0.rpgsave" || stemLower == "file0" || stemLower == "autosave" {
            return L10n.string("自动存档")
        }
        if let n = slotNumber(for: fileName) {
            return L10n.format("存档 %lld", n)
        }
        if stemLower == "save" {
            return L10n.string("游戏存档")
        }
        if isConfig {
            return L10n.string("游戏配置文件")
        }
        return fileName
    }

    public static func slotNumber(for fileName: String) -> Int? {
        let stem = (fileName as NSString).deletingPathExtension.lowercased()
        for prefix in ["file", "save"] {
            guard stem.hasPrefix(prefix) else { continue }
            let rest = String(stem.dropFirst(prefix.count))
            guard !rest.isEmpty, rest.allSatisfy(\.isNumber), let n = Int(rest), n > 0 else {
                continue
            }
            return n
        }
        return nil
    }
}

/// 一次列出的结果。
public struct SaveListing: Sendable {
    /// 存档目录（`nil` = 不知道在哪，与「还没存档」是两件事）。
    public let dir: String?
    public let items: [SaveItem]

    public init(dir: String?, items: [SaveItem]) {
        self.dir = dir
        self.items = items
    }

    /// 有没有存档（不含配置）。
    public var hasSaves: Bool {
        items.contains { !$0.isConfig }
    }
}

// MARK: - 探测 + 列出

public enum SaveStore {

    /// 探测并列出某个游戏的存档。
    ///
    /// - Parameters:
    ///   - gamePath: 游戏的 gamePath（可能是文件，内部会反推目录）
    ///   - engine: 引擎 folder
    ///   - fileManager: 注入用
    ///
    /// - Returns: 列表结果。`dir == nil` 表示不知道存档在哪（不是「没有存档」）
    public static func list(
        gamePath: String, engine: String, overrideDirectory: String? = nil,
        fileManager: FileManager = .default
    ) -> SaveListing {
        let root = DetectPath.gameDirForFiles(gamePath)

        // 读出所有可能的目录快照
        let wwwSave = snapshot(path: (root as NSString).appendingPathComponent("www/save"), fm: fileManager)
        let gameSave = snapshot(path: (root as NSString).appendingPathComponent("save"), fm: fileManager)
        let dataDir = snapshot(path: (root as NSString).appendingPathComponent("Data"), fm: fileManager)
        let saveDir = snapshot(path: (root as NSString).appendingPathComponent("Save"), fm: fileManager)
        let rootSnap = snapshot(path: root, fm: fileManager)

        // Ren'Py 的外部目录（`~/Library/RenPy/<游戏名>/`）
        //
        // 游戏名取自路径的目录名，不用 gameTitle —— 后者是用户可改的显示名。
        let gameName = (root as NSString).lastPathComponent
        let external = snapshot(
            path: (NSHomeDirectory() as NSString)
                .appendingPathComponent("Library/RenPy/\(gameName)"),
            fm: fileManager)

        let (packageMain, realGameRoot) = locatePackageMain(
            root: root, engine: engine, fileManager: fileManager)

        let location: SaveLocation?
        if let overrideDirectory, !overrideDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: overrideDirectory, isDirectory: &isDirectory),
                  isDirectory.boolValue,
                  fileManager.isReadableFile(atPath: overrideDirectory) else {
                // 手动指定的目录被移动或删除：仍然保持 unknown，不把它伪装成空目录。
                return SaveListing(dir: nil, items: [])
            }
            location = SaveLocation(dir: overrideDirectory)
        } else {
            location = SaveLocate.detect(
                engine: engine,
                wwwSave: wwwSave, gameSave: gameSave,
                dataDir: dataDir, saveDir: saveDir,
                root: rootSnap, external: external,
                packageMain: packageMain,
                // 传真正的游戏根（不是 root —— root 可能是 `…/www/save`）：目标目录可能还
                // 不存在（用户没存过档），那时也要能拼出完整路径。
                gameRoot: realGameRoot)
        }

        guard let location else {
            // 不知道在哪 —— 与「空」是两件事
            return SaveListing(dir: nil, items: [])
        }

        // 列出那个目录里的文件
        let entries = (try? fileManager.contentsOfDirectory(atPath: location.dir)) ?? []
        var classified = SaveEntries.classify(entries: entries, engine: engine)

        // 用户手动指定目录时，未知引擎不能因为没有内置扩展名规则而显示空列表。
        // 这里退回到“目录内的安全普通文件”，导出本来也会打包整个目录。
        // 自动探测仍然保持严格规则，避免误把游戏目录里的普通文件当存档。
        if overrideDirectory != nil && classified.slots.isEmpty && classified.configs.isEmpty {
            let files = entries.filter { name in
                guard SaveManifestParser.isSafeFileName(name) else { return false }
                let full = (location.dir as NSString).appendingPathComponent(name)
                var isDirectory: ObjCBool = false
                return fileManager.fileExists(atPath: full, isDirectory: &isDirectory)
                    && !isDirectory.boolValue
            }.sorted(by: SaveEntries.naturalCompare)
            classified = (slots: files, configs: [])
        }

        var items: [SaveItem] = []
        for name in classified.slots + classified.configs {
            let full = (location.dir as NSString).appendingPathComponent(name)
            let attrs = try? fileManager.attributesOfItem(atPath: full)
            items.append(SaveItem(
                name: name,
                size: attrs?[.size] as? Int64,
                modified: attrs?[.modificationDate] as? Date,
                isConfig: classified.configs.contains(name)
            ))
        }
        return SaveListing(dir: location.dir, items: items)
    }

    /// 建一个目录快照（目录不存在时返回 nil）。
    private static func snapshot(path: String, fm: FileManager) -> DirSnapshot? {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        let entries = (try? fm.contentsOfDirectory(atPath: path)) ?? []
        return DirSnapshot(path: path, entries: entries)
    }

    /// 找 `package.json` 的 `main`，同时确定真正的游戏根。
    ///
    /// - Returns: (main 字段, 游戏根目录)。找不到 package.json 时 main 为 nil，
    /// 根目录退回传进来的 `root`。
    ///
    /// 需要往上找：`gamePath` 可能是存档文件本身（`…/www/save/file1.rpgsave`），那时
    /// `gameDirForFiles` 得到的是 `…/www/save`，而 `package.json` 在游戏根。
    /// 上限 2 层，与 `ImportTarget.maxAscend` 同一个取向，再深就不是游戏目录了。
    static func locatePackageMain(
        root: String, engine: String, fileManager: FileManager
    ) -> (main: String?, gameRoot: String) {
        guard engine == "nwjs" else { return (nil, root) }

        var candidate = root
        for _ in 0...2 {
            let pkgPath = (candidate as NSString).appendingPathComponent("package.json")
            if let data = fileManager.contents(atPath: pkgPath),
               let obj = try? JSONDecoder().decode([String: JSONValue].self, from: data) {
                return (obj["main"]?.stringValue, candidate)
            }
            let parent = (candidate as NSString).deletingLastPathComponent
            if parent == candidate || parent.isEmpty || parent == "/" { break }
            candidate = parent
        }
        return (nil, root)
    }
}
