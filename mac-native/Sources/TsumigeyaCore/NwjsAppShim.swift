// NW.js 兼容清单目录：新版 NW.js 按 Chrome 扩展语义要求 package.json 非空 name 且严格 JSON。
// 在 <dataDir>/nwjs-apps/<hash12>/ 生成重写后的 package.json 并符号链接顶层条目，不改游戏文件也不变存档路径。
import Foundation

public enum NwjsAppShim {

    public static func root(dataDir: String) -> String {
        (dataDir as NSString).appendingPathComponent("nwjs-apps")
    }

    public static func appDir(dataDir: String, folder: String) -> String {
        (root(dataDir: dataDir) as NSString)
            .appendingPathComponent(String(sha1Hex(folder).prefix(12)))
    }

    public static func packagePath(folder: String) -> String {
        (folder as NSString).appendingPathComponent("package.json")
    }

    /// `package.json` 校验状态：`loose` 表示 Foundation 可解析但含尾逗号等非严格语法，仍需经兼容目录重写。
    public enum ManifestStatus: Sendable, Equatable {
        case missing
        case unreadable
        case nameInvalid
        case loose
        case ok
    }

    /// 清单状态（只读，不写盘）。
    public static func manifestStatus(
        folder: String, fileManager: FileManager = .default
    ) -> ManifestStatus {
        guard let data = fileManager.contents(atPath: packagePath(folder: folder)) else {
            return .missing
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .unreadable
        }
        if !isValidAppName(object["name"]) { return .nameInvalid }
        return StrictJSON.isValid(data) ? .ok : .loose
    }

    /// `name` 是否合法（NW.js / Chrome 扩展的判据：非空、非下划线开头）。
    public static func isValidAppName(_ value: Any?) -> Bool {
        guard let raw = value as? String else { return false }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return !trimmed.hasPrefix("_")
    }

    /// 这个游戏是否需要兼容目录（`name` 不合格，或清单不是严格 JSON）。
    public static func requiresRepair(folder: String, fileManager: FileManager = .default) -> Bool {
        switch manifestStatus(folder: folder, fileManager: fileManager) {
        case .nameInvalid, .loose: return true
        case .missing, .unreadable, .ok: return false
        }
    }

    /// 补好的 name：`<slug>-<sha1 前8>`。
    ///
    /// slug 只保留 `a-z0-9` 和单个 `-`（Chrome 对 name 无字符限制，但路径/目录名要安全），
    /// 空 slug（例如目录名全是中文）回落到 `game`。
    public static func appName(for folder: String) -> String {
        let base = (folder as NSString).lastPathComponent.lowercased()
        var slug = ""
        var lastWasDash = false
        for scalar in base.unicodeScalars {
            let isLower = scalar.value >= 97 && scalar.value <= 122
            let isDigit = scalar.value >= 48 && scalar.value <= 57
            if isLower || isDigit {
                slug.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash, !slug.isEmpty {
                slug.append("-")
                lastWasDash = true
            }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        if slug.isEmpty { slug = "game" }
        let hash = sha1Hex(folder).prefix(8)
        return "\(slug.prefix(32))-\(hash)"
    }

    /// 生成 / 更新兼容目录，返回要传给 nw.js 的目录；不需要或无法处理时返回 nil。
    ///
    /// 幂等：内容一致时不写盘；链接指向不对时重建那一条。
    /// 任何一步失败都返回 nil，由调用方退回「直接用游戏目录」——不能因为兼容层
    /// 出问题就把本来能跑的游戏也搞成不跑。
    public static func ensure(
        dataDir: String, folder: String, fileManager: FileManager = .default
    ) -> String? {
        let fm = fileManager
        let manifestPath = packagePath(folder: folder)
        guard let original = fm.contents(atPath: manifestPath),
              let object = try? JSONSerialization.jsonObject(with: original) as? [String: Any]
        else { return nil }

        let name = appName(for: folder)
        let needsName = !isValidAppName(object["name"])
        // 不严格（尾逗号之类）也要重写：nw.js 的 JSON.parse 不认这种写法
        let needsStrictRewrite = !StrictJSON.isValid(original)
        guard needsName || needsStrictRewrite else { return nil }

        var repaired = object
        if needsName { repaired["name"] = name }
        // sortedKeys：让同一份清单每次序列化结果一致，`ensure` 才能做「内容没变就不写」
        guard let payload = try? JSONSerialization.data(
            withJSONObject: repaired, options: [.prettyPrinted, .sortedKeys])
        else { return nil }

        let shim = appDir(dataDir: dataDir, folder: folder)
        let shimManifest = (shim as NSString).appendingPathComponent("package.json")

        do {
            var isDir: ObjCBool = false
            if !fm.fileExists(atPath: shim, isDirectory: &isDir) || !isDir.boolValue {
                try fm.createDirectory(atPath: shim, withIntermediateDirectories: true)
            }
            if fm.contents(atPath: shimManifest) != payload {
                try payload.write(to: URL(fileURLWithPath: shimManifest), options: .atomic)
            }

            // 顶层条目逐个链接（package.json 除外：用我们补好的那份）
            let entries = (try? fm.contentsOfDirectory(atPath: folder)) ?? []
            var wanted = Set<String>()
            for entry in entries where entry != "package.json" {
                wanted.insert(entry)
                let source = (folder as NSString).appendingPathComponent(entry)
                let link = (shim as NSString).appendingPathComponent(entry)
                if let destination = try? fm.destinationOfSymbolicLink(atPath: link) {
                    if destination == source { continue }
                    try? fm.removeItem(atPath: link)
                } else if fm.fileExists(atPath: link) {
                    // 不是链接的真实文件：不删（可能是用户自己放的），跳过
                    continue
                }
                try fm.createSymbolicLink(atPath: link, withDestinationPath: source)
            }

            // 游戏目录里已经没有的条目：只清理自己建的链接，真实文件不碰
            for stale in ((try? fm.contentsOfDirectory(atPath: shim)) ?? [])
            where stale != "package.json" && !wanted.contains(stale) {
                let path = (shim as NSString).appendingPathComponent(stale)
                if (try? fm.destinationOfSymbolicLink(atPath: path)) != nil {
                    try? fm.removeItem(atPath: path)
                }
            }
        } catch {
            return nil
        }
        return shim
    }

    /// Electron Tyrano ASAR 缓存标记文件，用于判断派生目录是否可安全跳过重复解包及安全清理。
    public static let asarStampFilename = ".tsumigeya-asar-stamp"

    /// 判断目录是否为未解包的 Electron Tyrano `.asar` 作品（根目录无已展开 `tyrano/`）。
    public static func isTyranoAsarGame(
        folder: String, fileManager: FileManager = .default
    ) -> Bool {
        let root = URL(fileURLWithPath: folder)
        let looseTyrano = root.appendingPathComponent("tyrano").path
        var isDir: ObjCBool = false
        if fileManager.fileExists(atPath: looseTyrano, isDirectory: &isDir), isDir.boolValue {
            return false
        }
        guard let asarURL = AsarArchive.locateAppAsar(in: root, fileManager: fileManager),
              let archive = try? AsarArchive.inspect(at: asarURL) else {
            return false
        }
        return archive.isTyranoArchive
    }

    /// 为 Electron Tyrano `.asar` 作品准备 NW.js 兼容缓存目录（不改动游戏原文件）。
    /// 幂等：依据 `app.asar` 路径、大小与修改时间生成 stamp，一致时直接复用缓存。
    public static func ensureAsarApp(
        dataDir: String, folder: String, fileManager: FileManager = .default
    ) -> String? {
        let fm = fileManager
        let root = URL(fileURLWithPath: folder)
        guard let asarURL = AsarArchive.locateAppAsar(in: root, fileManager: fm) else {
            return nil
        }

        let attrs = try? fm.attributesOfItem(atPath: asarURL.path)
        let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let modTime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let stamp = Data("\(asarURL.path)|\(fileSize)|\(Int64(modTime))\n".utf8)

        let shim = appDir(dataDir: dataDir, folder: folder)
        let shimURL = URL(fileURLWithPath: shim, isDirectory: true)
        let stampURL = shimURL.appendingPathComponent(asarStampFilename)
        let manifestURL = shimURL.appendingPathComponent("package.json")

        if fm.contents(atPath: stampURL.path) == stamp,
           fm.fileExists(atPath: manifestURL.path) {
            return shim
        }

        do {
            if fm.fileExists(atPath: shim) {
                try fm.removeItem(atPath: shim)
            }
            try fm.createDirectory(at: shimURL, withIntermediateDirectories: true)
            _ = try AsarArchive.extract(archive: asarURL, to: shimURL, fileManager: fm)

            // 链接同名 `app.asar.unpacked` 中的未打包资源
            let unpackedURL = URL(fileURLWithPath: asarURL.path + ".unpacked", isDirectory: true)
            var isUnpackedDir: ObjCBool = false
            if fm.fileExists(atPath: unpackedURL.path, isDirectory: &isUnpackedDir), isUnpackedDir.boolValue {
                linkUnpackedEntries(from: unpackedURL, to: shimURL, fileManager: fm)
            }

            // 生成 NW.js 可加载的 package.json（Electron 的 main 通常是 main.js，需指向 HTML 入口）
            var manifest: [String: Any] = [:]
            if let existingData = fm.contents(atPath: manifestURL.path),
               let parsed = try? JSONSerialization.jsonObject(with: existingData) as? [String: Any] {
                manifest = parsed
            }
            if !isValidAppName(manifest["name"]) {
                manifest["name"] = appName(for: folder)
            }
            let currentMain = (manifest["main"] as? String ?? "").lowercased()
            if !currentMain.hasSuffix(".html") && !currentMain.hasSuffix(".htm") {
                manifest["main"] = resolveAsarEntryHTML(in: shimURL, fileManager: fm)
            }
            let payload = try JSONSerialization.data(
                withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            try payload.write(to: manifestURL, options: .atomic)
            try stamp.write(to: stampURL, options: .atomic)
            return shim
        } catch {
            try? fm.removeItem(at: shimURL)
            return nil
        }
    }

    private static func resolveAsarEntryHTML(in shimURL: URL, fileManager: FileManager) -> String {
        for candidate in ["index.html", "www/index.html", "index.htm"] {
            if fileManager.fileExists(atPath: shimURL.appendingPathComponent(candidate).path) {
                return candidate
            }
        }
        return "index.html"
    }

    private static func linkUnpackedEntries(
        from sourceDir: URL, to destDir: URL, fileManager: FileManager
    ) {
        guard let items = try? fileManager.contentsOfDirectory(
            at: sourceDir, includingPropertiesForKeys: [.isDirectoryKey], options: []
        ) else { return }
        for item in items {
            let dest = destDir.appendingPathComponent(item.lastPathComponent)
            var isDir: ObjCBool = false
            let sourceIsDir = fileManager.fileExists(atPath: item.path, isDirectory: &isDir) && isDir.boolValue
            if sourceIsDir, fileManager.fileExists(atPath: dest.path, isDirectory: &isDir), isDir.boolValue {
                linkUnpackedEntries(from: item, to: dest, fileManager: fileManager)
                continue
            }
            if !fileManager.fileExists(atPath: dest.path) {
                try? fileManager.createSymbolicLink(at: dest, withDestinationURL: item)
            }
        }
    }

    /// 删除游戏时清掉它的兼容目录。兼容目录是可再生的派生产物（只有补过 name 的清单和符号链接），
    /// 不含用户数据，留着会在 `nwjs-apps/` 里堆成垃圾。
    /// 只在「目录里全是链接 + package.json」或带 ASAR 缓存标记时才删：万一用户在数据目录里手放了真实文件，
    /// 宁可留一个目录也不误删。
    public static func removeCache(
        dataDir: String, folder: String, fileManager: FileManager = .default
    ) {
        let fm = fileManager
        let shim = appDir(dataDir: dataDir, folder: folder)
        guard shim.hasPrefix(root(dataDir: dataDir) + "/") else { return }
        let stampPath = (shim as NSString).appendingPathComponent(asarStampFilename)
        if fm.fileExists(atPath: stampPath) {
            try? fm.removeItem(atPath: shim)
            return
        }
        guard let entries = try? fm.contentsOfDirectory(atPath: shim) else { return }
        for entry in entries {
            let path = (shim as NSString).appendingPathComponent(entry)
            guard entry == "package.json"
                || (try? fm.destinationOfSymbolicLink(atPath: path)) != nil
            else { return }
        }
        try? fm.removeItem(atPath: shim)
    }
}
