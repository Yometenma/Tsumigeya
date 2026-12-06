// 启动前游戏目录只读体检：检测 Shift-JIS 乱码文件名、缺失/损坏入口、空脚本与冲突翻译插件。
import Foundation

public struct MojibakeEntry: Sendable, Equatable {
    public let relativePath: String
    public let recoveredName: String?

    public init(relativePath: String, recoveredName: String?) {
        self.relativePath = relativePath
        self.recoveredName = recoveredName
    }
}

public struct GameFolderHealthReport: Sendable, Equatable {
    public let mojibakeEntries: [MojibakeEntry]
    public let missingEntryPath: String?
    public let brokenCoreFiles: [String]
    public let emptyScriptFiles: [String]
    public let conflictingTranslationPlugins: [String]
    public let truncatedByBudget: Bool

    public init(
        mojibakeEntries: [MojibakeEntry] = [],
        missingEntryPath: String? = nil,
        brokenCoreFiles: [String] = [],
        emptyScriptFiles: [String] = [],
        conflictingTranslationPlugins: [String] = [],
        truncatedByBudget: Bool = false
    ) {
        self.mojibakeEntries = mojibakeEntries
        self.missingEntryPath = missingEntryPath
        self.brokenCoreFiles = brokenCoreFiles
        self.emptyScriptFiles = emptyScriptFiles
        self.conflictingTranslationPlugins = conflictingTranslationPlugins
        self.truncatedByBudget = truncatedByBudget
    }

    public var isHealthy: Bool {
        mojibakeEntries.isEmpty
            && missingEntryPath == nil
            && brokenCoreFiles.isEmpty
            && emptyScriptFiles.isEmpty
            && conflictingTranslationPlugins.isEmpty
    }
}

public enum GameFolderHealthCheck {
    private static let maxScannedEntries = 4000
    private static let maxDepth = 6
    private static let ignoredDirectories: Set<String> = [
        ".git", "node_modules", ".tsumigeya-assist", ".tsumigeya-bak", "__MACOSX"
    ]
    private static let scriptExtensions: Set<String> = [
        "js", "json", "rpy", "rpyc", "ks", "tjs", "rvdata2", "rxdata", "rvdata", "ldb"
    ]
    private static let conflictPluginKeywords: [String] = [
        "mtooltranslator", "translationmanager", "translator++"
    ]

    public static func scan(
        folder: String,
        engine: String,
        fileManager: FileManager = .default
    ) -> GameFolderHealthReport {
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: folder, isDirectory: &isDir), isDir.boolValue else {
            return GameFolderHealthReport()
        }

        let rootURL = URL(fileURLWithPath: folder, isDirectory: true)
        var mojibake: [MojibakeEntry] = []
        var emptyScripts: [String] = []
        var conflictPlugins: [String] = []
        var scanned = 0
        var truncated = false

        let (missingEntry, brokenCore) = checkEngineCore(
            root: rootURL, engine: engine, fileManager: fileManager)
        let brokenCoreSet = Set(brokenCore)

        var stack: [(url: URL, rel: String, depth: Int)] = [(rootURL, "", 0)]
        while let current = stack.popLast() {
            guard current.depth <= maxDepth else { continue }
            guard let children = try? fileManager.contentsOfDirectory(
                at: current.url,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for child in children {
                scanned += 1
                if scanned > maxScannedEntries {
                    truncated = true
                    break
                }

                let name = child.lastPathComponent
                let rel = current.rel.isEmpty ? name : "\(current.rel)/\(name)"
                let values = try? child.resourceValues(
                    forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
                let isSymlink = values?.isSymbolicLink ?? false
                let isSubdir = values?.isDirectory ?? false

                let detected = detectMojibake(filename: name)
                if detected.isMojibake {
                    mojibake.append(MojibakeEntry(
                        relativePath: rel, recoveredName: detected.recovered))
                }

                if isSymlink { continue }
                if isSubdir {
                    if !ignoredDirectories.contains(name) {
                        stack.append((child, rel, current.depth + 1))
                    }
                    continue
                }

                let ext = child.pathExtension.lowercased()
                if scriptExtensions.contains(ext), !brokenCoreSet.contains(rel) {
                    let size = values?.fileSize ?? 0
                    if isZeroOrAllNull(url: child, fileSize: size) {
                        emptyScripts.append(rel)
                    }
                }

                if engine == "nwjs", ext == "js", isInsidePluginsFolder(relativePath: rel) {
                    let lower = name.lowercased()
                    if conflictPluginKeywords.contains(where: { lower.contains($0) }) {
                        conflictPlugins.append(rel)
                    }
                }
            }
            if truncated { break }
        }

        mojibake.sort { $0.relativePath < $1.relativePath }
        emptyScripts.sort()
        conflictPlugins.sort()
        conflictPlugins = Array(Set(conflictPlugins)).sorted()

        return GameFolderHealthReport(
            mojibakeEntries: mojibake,
            missingEntryPath: missingEntry,
            brokenCoreFiles: brokenCore.sorted(),
            emptyScriptFiles: emptyScripts,
            conflictingTranslationPlugins: conflictPlugins,
            truncatedByBudget: truncated
        )
    }

    /// 检测文件名是否含替换字符或为 Shift-JIS 字节经 MacRoman/CP1252 误解码的乱码。
    public static func detectMojibake(filename: String) -> (isMojibake: Bool, recovered: String?) {
        if filename.unicodeScalars.contains("\u{FFFD}") {
            return (true, nil)
        }
        var nonASCII = 0
        for scalar in filename.unicodeScalars {
            if isJapaneseOrCJK(scalar) { return (false, nil) }
            if scalar.value >= 0x80 { nonASCII += 1 }
        }
        guard nonASCII >= 2 else { return (false, nil) }

        for encoding in [String.Encoding.macOSRoman, .windowsCP1252, .isoLatin1] {
            guard let raw = filename.data(using: encoding, allowLossyConversion: false),
                  let decoded = String(data: raw, encoding: .shiftJIS),
                  !decoded.isEmpty,
                  decoded != filename,
                  !decoded.unicodeScalars.contains("\u{FFFD}")
            else { continue }

            var japaneseCount = 0
            var hasControl = false
            for scalar in decoded.unicodeScalars {
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    hasControl = true
                    break
                }
                if isJapaneseOrCJK(scalar) {
                    japaneseCount += 1
                }
            }
            if !hasControl && japaneseCount >= 2 {
                return (true, decoded)
            }
        }
        return (false, nil)
    }

    private static func isJapaneseOrCJK(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x3040...0x30FF, 0x4E00...0x9FFF:
            return true
        default:
            return false
        }
    }

    private static func isInsidePluginsFolder(relativePath: String) -> Bool {
        let lower = relativePath.lowercased()
        return lower.hasPrefix("js/plugins/") || lower.hasPrefix("www/js/plugins/")
    }

    private static func checkEngineCore(
        root: URL, engine: String, fileManager: FileManager
    ) -> (missingEntry: String?, brokenCore: [String]) {
        guard engine == "nwjs" || engine == "tyrano" else {
            return (nil, [])
        }
        let topEntries = (try? fileManager.contentsOfDirectory(atPath: root.path)) ?? []
        guard !topEntries.isEmpty else { return (nil, []) }

        var missingEntry: String?
        var broken: [String] = []

        let entryRel = resolveWebEntryPath(root: root, fileManager: fileManager)
        let entryURL = root.appendingPathComponent(entryRel)
        if !fileManager.fileExists(atPath: entryURL.path) {
            missingEntry = entryRel
        } else if isZeroOrAllNull(url: entryURL) {
            broken.append(entryRel)
        }

        let coreCandidates = engine == "tyrano"
            ? ["tyrano/tyrano.js", "www/tyrano/tyrano.js"]
            : ["js/main.js", "www/js/main.js", "js/rmmz_core.js", "js/rpg_core.js", "www/js/rpg_core.js"]
        for rel in coreCandidates {
            let url = root.appendingPathComponent(rel)
            if fileManager.fileExists(atPath: url.path), isZeroOrAllNull(url: url) {
                broken.append(rel)
            }
        }
        return (missingEntry, broken)
    }

    private static func resolveWebEntryPath(root: URL, fileManager: FileManager) -> String {
        let manifestURL = root.appendingPathComponent("package.json")
        if let data = fileManager.contents(atPath: manifestURL.path),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let main = obj["main"] as? String {
            let trimmed = main.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !trimmed.contains("://") {
                return trimmed
            }
        }
        if fileManager.fileExists(atPath: root.appendingPathComponent("www/index.html").path) {
            return "www/index.html"
        }
        return "index.html"
    }

    private static func isZeroOrAllNull(url: URL, fileSize: Int? = nil) -> Bool {
        let size: Int
        if let fileSize {
            size = fileSize
        } else if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let num = attrs[.size] as? NSNumber {
            size = num.intValue
        } else {
            return false
        }
        if size == 0 { return true }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let sample = (try? handle.read(upToCount: min(size, 512))) ?? Data()
        guard !sample.isEmpty else { return true }
        return sample.allSatisfy { $0 == 0 }
    }
}
