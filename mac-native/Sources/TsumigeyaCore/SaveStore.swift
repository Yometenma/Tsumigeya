// 存档目录 IO：导出覆盖整个目录，运行中禁止读写；导入按校验 → 幂等备份（不覆盖已有 .tsumigeya-bak）→ 写入执行。
import Foundation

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
        winePrefix: String? = nil, gameTitle: String? = nil,
        fileManager: FileManager = .default
    ) -> SaveListing {
        let root = DetectPath.gameDirForFiles(gamePath)
        let canonical = WineRuntime.canonicalEngine(engine)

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
            let wineCandidates: [WineSaveCandidate]
            let wineHints: [String]
            if canonical == "wine" {
                wineCandidates = collectWineSaveCandidates(
                    root: root,
                    winePrefix: winePrefix,
                    fileManager: fileManager
                )
                wineHints = collectWineMatchHints(
                    root: root,
                    gamePath: gamePath,
                    gameTitle: gameTitle,
                    fileManager: fileManager
                )
            } else {
                wineCandidates = []
                wineHints = []
            }
            location = SaveLocate.detect(
                engine: engine,
                wwwSave: wwwSave, gameSave: gameSave,
                dataDir: dataDir, saveDir: saveDir,
                root: rootSnap, external: external,
                packageMain: packageMain,
                // 传真正的游戏根（不是 root —— root 可能是 `…/www/save`）：目标目录可能还
                // 不存在（用户没存过档），那时也要能拼出完整路径。
                gameRoot: realGameRoot,
                wineCandidates: wineCandidates,
                wineMatchHints: wineHints)
        }

        guard let location else {
            // 不知道在哪 —— 与「空」是两件事
            return SaveListing(dir: nil, items: [])
        }

        // 列出那个目录里的文件
        let rawEntries = (try? fileManager.contentsOfDirectory(atPath: location.dir)) ?? []
        let entries: [String]
        if canonical == "wine" {
            // Wine 存档目录可能混有子目录或符号链接，只把安全普通文件交给分类器。
            entries = rawEntries.filter { name in
                guard SaveManifestParser.isSafeFileName(name) else { return false }
                let full = (location.dir as NSString).appendingPathComponent(name)
                let attrs = try? fileManager.attributesOfItem(atPath: full)
                return attrs?[.type] as? FileAttributeType == .typeRegular
            }
        } else {
            entries = rawEntries
        }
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

    // MARK: - Wine 只读存档候选扫描

    private static let wineGameSaveFolderNames: Set<String> = [
        "save", "saves", "savedata", "save_data", "savedgames", "userdata",
    ]

    private static let wineIgnoredProfileNames: Set<String> = [
        "public", "all users", "default", "default user",
    ]

    private static let wineIgnoredSubdirNames: Set<String> = [
        "microsoft", "windows", "wine", "temp", "tmp", "unity",
        "intel", "nvidia", "amd", "crashdumps", "d3dscache", "cache", "logs",
        "macromedia", "adobe", "google", "mozilla", "apple computer",
    ]

    static func collectWineMatchHints(
        root: String,
        gamePath: String,
        gameTitle: String?,
        fileManager: FileManager
    ) -> [String] {
        var hints: [String] = []
        let folderName = (root as NSString).lastPathComponent
        if !folderName.isEmpty { hints.append(folderName) }
        if let gameTitle, !gameTitle.isEmpty { hints.append(gameTitle) }
        if DetectPath.pathExtLower(gamePath) == "exe" {
            let stem = ((gamePath as NSString).lastPathComponent as NSString).deletingPathExtension
            if !stem.isEmpty { hints.append(stem) }
        }
        let rootEntries = (try? fileManager.contentsOfDirectory(atPath: root)) ?? []
        for entry in rootEntries {
            let lower = entry.lowercased()
            if lower.hasSuffix("_data") && entry.count > 5 {
                hints.append(String(entry.dropLast(5)))
            } else if lower.hasSuffix(".exe") && !lower.contains("unitycrashhandler") && !lower.contains("unins") {
                hints.append((entry as NSString).deletingPathExtension)
            }
        }
        return hints
    }

    static func collectWineSaveCandidates(
        root: String,
        winePrefix: String?,
        fileManager: FileManager
    ) -> [WineSaveCandidate] {
        var candidates: [WineSaveCandidate] = []

        // ① 游戏目录内常见存档子目录与 Data 目录
        let rootEntries = ((try? fileManager.contentsOfDirectory(atPath: root)) ?? []).sorted()
        for entry in rootEntries where !entry.hasPrefix(".") {
            let full = (root as NSString).appendingPathComponent(entry)
            guard isNonSymlinkDirectory(full, fileManager: fileManager) else { continue }
            let lower = entry.lowercased()
            if wineGameSaveFolderNames.contains(lower) {
                let (files, latest) = regularFilesAndLatestDate(in: full, fileManager: fileManager)
                candidates.append(WineSaveCandidate(
                    path: full, relativeName: entry, entries: files,
                    latestModified: latest, source: .gameSubdir
                ))
            } else if lower == "data" {
                let (files, latest) = regularFilesAndLatestDate(in: full, fileManager: fileManager)
                candidates.append(WineSaveCandidate(
                    path: full, relativeName: entry, entries: files,
                    latestModified: latest, source: .gameDataDir
                ))
            }
        }

        // ② 独立容器 drive_c/users/<user> 下的 LocalLow / Roaming / Documents
        guard let winePrefix, !winePrefix.isEmpty else { return candidates }
        let driveC = URL(fileURLWithPath: WinePrefixManager.driveCPath(for: winePrefix))
            .standardizedFileURL.resolvingSymlinksInPath().path
        let usersDir = (driveC as NSString).appendingPathComponent("users")
        guard isNonSymlinkDirectory(usersDir, fileManager: fileManager) else { return candidates }

        let users = ((try? fileManager.contentsOfDirectory(atPath: usersDir)) ?? []).sorted()
        for user in users where !user.hasPrefix(".") && !wineIgnoredProfileNames.contains(user.lowercased()) {
            let userPath = (usersDir as NSString).appendingPathComponent(user)
            guard isDirectoryInsideDriveC(userPath, driveC: driveC, fileManager: fileManager) else { continue }

            let searchRoots: [(relative: String, source: WineSaveCandidate.Source)] = [
                ("AppData/LocalLow", .prefixLocalLow),
                ("AppData/Roaming", .prefixRoaming),
                ("Documents", .prefixDocuments),
            ]
            for item in searchRoots {
                let base = (userPath as NSString).appendingPathComponent(item.relative)
                // Wine 常把 Documents 符号链接到宿主机 ~/Documents，必须跳过指向容器外的目录。
                guard isDirectoryInsideDriveC(base, driveC: driveC, fileManager: fileManager) else { continue }
                scanWineProfileRoot(
                    base,
                    driveC: driveC,
                    source: item.source,
                    fileManager: fileManager,
                    into: &candidates
                )
            }
        }
        return candidates
    }

    private static func scanWineProfileRoot(
        _ base: String,
        driveC: String,
        source: WineSaveCandidate.Source,
        fileManager: FileManager,
        into out: inout [WineSaveCandidate]
    ) {
        let level1 = ((try? fileManager.contentsOfDirectory(atPath: base)) ?? []).sorted()
        for name1 in level1 where !name1.hasPrefix(".") {
            let lower1 = name1.lowercased()
            guard !wineIgnoredSubdirNames.contains(lower1) else { continue }
            let path1 = (base as NSString).appendingPathComponent(name1)
            guard isDirectoryInsideDriveC(path1, driveC: driveC, fileManager: fileManager) else { continue }

            let level2Dirs = ((try? fileManager.contentsOfDirectory(atPath: path1)) ?? [])
                .sorted()
                .filter { !$0.hasPrefix(".") && !wineIgnoredSubdirNames.contains($0.lowercased()) }
                .compactMap { name2 -> (name: String, path: String)? in
                    let p2 = (path1 as NSString).appendingPathComponent(name2)
                    guard isDirectoryInsideDriveC(p2, driveC: driveC, fileManager: fileManager) else { return nil }
                    return (name2, p2)
                }

            if !level2Dirs.isEmpty {
                for sub in level2Dirs {
                    let (files, latest) = regularFilesAndLatestDate(in: sub.path, fileManager: fileManager)
                    out.append(WineSaveCandidate(
                        path: sub.path,
                        relativeName: "\(name1)/\(sub.name)",
                        entries: files,
                        latestModified: latest,
                        source: source
                    ))
                }
            }

            if lower1 != "my games" {
                let (files, latest) = regularFilesAndLatestDate(in: path1, fileManager: fileManager)
                if !files.isEmpty || level2Dirs.isEmpty {
                    out.append(WineSaveCandidate(
                        path: path1,
                        relativeName: name1,
                        entries: files,
                        latestModified: latest,
                        source: source
                    ))
                }
            }
        }
    }

    private static func isNonSymlinkDirectory(_ path: String, fileManager: FileManager) -> Bool {
        guard let attrs = try? fileManager.attributesOfItem(atPath: path),
              let type = attrs[.type] as? FileAttributeType else { return false }
        return type == .typeDirectory
    }

    private static func isDirectoryInsideDriveC(_ path: String, driveC: String, fileManager: FileManager) -> Bool {
        guard isNonSymlinkDirectory(path, fileManager: fileManager) else { return false }
        let resolved = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        return resolved == driveC || resolved.hasPrefix(driveC + "/")
    }

    private static func regularFilesAndLatestDate(
        in dir: String,
        fileManager: FileManager
    ) -> (files: [String], latest: Date?) {
        let entries = ((try? fileManager.contentsOfDirectory(atPath: dir)) ?? []).sorted()
        var files: [String] = []
        var latest: Date?
        for name in entries where SaveManifestParser.isSafeFileName(name) {
            let full = (dir as NSString).appendingPathComponent(name)
            guard let attrs = try? fileManager.attributesOfItem(atPath: full),
                  attrs[.type] as? FileAttributeType == .typeRegular else { continue }
            files.append(name)
            if !SaveLocate.isWineNoiseFile(name), let mod = attrs[.modificationDate] as? Date {
                if let current = latest {
                    if mod > current { latest = mod }
                } else {
                    latest = mod
                }
            }
        }
        return (files, latest)
    }
}
