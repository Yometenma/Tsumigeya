import Foundation
import TsumigeyaCore

struct ImportedGameCandidate: Sendable {
    let folder: String
    let title: String
    let engine: String
}

enum GameImportError: LocalizedError {
    case securityScopeDenied
    case zipExtractFailed(String)
    case copyFailed(String)
    case emptyFolder

    var errorDescription: String? {
        switch self {
        case .securityScopeDenied: return L("无法获取所选文件或目录的访问权限。")
        case .zipExtractFailed(let msg): return msg
        case .copyFailed(let msg): return L("复制游戏文件失败：%@", msg)
        case .emptyFolder: return L("导入的目录为空，未找到游戏文件。")
        }
    }
}

enum GameImportService {

    /// App 沙盒内开放给 iOS「文件」App 的游戏根目录：`Documents/Games/`。
    static var gamesRootDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents", isDirectory: true)
        let games = docs.appendingPathComponent("Games", isDirectory: true)
        _ = DataDir.ensureDirectory(games)
        return games
    }

    private static let sandboxGamesMarker = "/Documents/Games/"

    /// 将旧沙盒容器 UUID 下的 `/Documents/Games/...` 路径重映射到当前沙盒目录。
    static func rebaseSandboxPath(_ rawPath: String) -> String {
        guard let range = rawPath.range(of: sandboxGamesMarker) else { return rawPath }
        let relative = String(rawPath[range.upperBound...])
        guard !relative.isEmpty else { return rawPath }
        return gamesRootDirectory.appendingPathComponent(relative).path
    }

    /// 每次启动时自动修复因 Xcode 重装、升级或 7 天续签导致沙盒容器 UUID 变化的游戏路径。
    static func rebaseLibrarySandboxPathsIfNeeded(dataDir: String) {
        guard !dataDir.isEmpty else { return }
        let gamesURL = URL(fileURLWithPath: dataDir, isDirectory: true).appendingPathComponent("games.json")
        guard case .loaded(var map) = JSONStore.load(GameMap.self, from: gamesURL, quarantineCorrupt: false) else {
            return
        }
        var changed = false
        for (id, var record) in map.games {
            let rebased = rebaseSandboxPath(record.gamePath)
            if rebased != record.gamePath {
                let rebasedDir = DetectPath.gameDirForFiles(rebased)
                if FileManager.default.fileExists(atPath: rebasedDir) {
                    record.gamePath = rebased
                    if var args = record.gameArgs,
                       let saveDir = args["saveDirectory"]?.stringValue {
                        let rebasedSave = rebaseSandboxPath(saveDir)
                        if rebasedSave != saveDir {
                            args["saveDirectory"] = .string(rebasedSave)
                            record.gameArgs = args
                        }
                    }
                    map.games[id] = record
                    changed = true
                }
            }
        }
        if changed {
            _ = JSONStore.save(map, to: gamesURL)
        }
    }

    /// 导入用户通过系统文件选择器选中的目录或 `.zip` 文件，统一落地到 `Documents/Games/`。
    static func importItem(from sourceURL: URL) async throws -> ImportedGameCandidate {
        try await Task.detached(priority: .userInitiated) {
            let scoped = sourceURL.startAccessingSecurityScopedResource()
            defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

            let fm = FileManager.default
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else {
                throw GameImportError.securityScopeDenied
            }

            let baseName = sourceURL.deletingPathExtension().lastPathComponent
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let safeFolderName = sanitizeFolderName(baseName.isEmpty ? "Game" : baseName)
            let targetDir = uniqueDestination(named: safeFolderName, in: gamesRootDirectory)

            let ext = sourceURL.pathExtension.lowercased()
            if !isDir.boolValue && (ext == "zip" || ext == "7z") {
                try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
                let err: String?
                if ext == "7z" {
                    err = SevenZipReader.extract(archive: sourceURL.path, to: targetDir.path, fileManager: fm)
                } else {
                    err = ZipReader.extract(archive: sourceURL.path, to: targetDir.path, fileManager: fm)
                }
                if let err {
                    try? fm.removeItem(at: targetDir)
                    throw GameImportError.zipExtractFailed(err)
                }
                flattenSingleWrapperDirectoryIfNeeded(at: targetDir, fileManager: fm)
            } else if isDir.boolValue {
                do {
                    try fm.copyItem(at: sourceURL, to: targetDir)
                } catch {
                    throw GameImportError.copyFailed(error.localizedDescription)
                }
            } else {
                // 单文件（例如单独选了 index.html / Game.exe）取其父目录或报错
                throw GameImportError.copyFailed(L("请选择完整的游戏文件夹、.zip 或 .7z 压缩包。"))
            }

            let detected = detectCandidate(at: targetDir, fallbackTitle: baseName.isEmpty ? targetDir.lastPathComponent : baseName)
            return detected
        }.value
    }

    /// 扫描 `Documents/Games/` 下用户通过 iOS「文件」App 或 Finder 直接拷入的未入库游戏目录。
    static func scanDocumentsGames(existing: GameMap) async -> [ImportedGameCandidate] {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let root = gamesRootDirectory
            guard let items = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { return [] }

            let existingNames = Set(existing.ordered.compactMap { record -> String? in
                let dir = DetectPath.gameDirForFiles(rebaseSandboxPath(record.gamePath))
                return URL(fileURLWithPath: dir).standardizedFileURL.lastPathComponent.lowercased()
            })

            var results: [ImportedGameCandidate] = []
            for url in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                guard isDir else { continue }
                if LibraryIntake.duplicateFolder(url.path, in: existing) != nil { continue }
                if existingNames.contains(url.lastPathComponent.lowercased()) { continue }
                results.append(detectCandidate(at: url, fallbackTitle: url.lastPathComponent))
            }
            return results
        }.value
    }

    static func detectCandidate(at folderURL: URL, fallbackTitle: String) -> ImportedGameCandidate {
        if IOSRuntimeRegistry.findTyranoAsar(in: folderURL) != nil {
            let title = (try? LibraryIntake.inspectFolder(folderURL.path))?.title ?? fallbackTitle
            return ImportedGameCandidate(folder: folderURL.path, title: title, engine: "tyrano")
        }
        if GodotWebRuntimeManager.detectPack(in: folderURL) != nil {
            let title = (try? LibraryIntake.inspectFolder(folderURL.path))?.title ?? fallbackTitle
            return ImportedGameCandidate(folder: folderURL.path, title: title, engine: "godot")
        }
        if let candidate = try? LibraryIntake.inspectFolder(folderURL.path) {
            return ImportedGameCandidate(folder: folderURL.path, title: candidate.title, engine: candidate.engine)
        }
        if let project = try? AssistanceProject.detect(folder: folderURL.path) {
            let engine = project.engine == .tyrano ? "tyrano" : "nwjs"
            return ImportedGameCandidate(folder: folderURL.path, title: fallbackTitle, engine: engine)
        }
        if IOSRuntimeRegistry.findHTMLIndex(in: folderURL) != nil {
            return ImportedGameCandidate(folder: folderURL.path, title: fallbackTitle, engine: "nwjs")
        }
        return ImportedGameCandidate(folder: folderURL.path, title: fallbackTitle, engine: "nwjs")
    }

    private static func flattenSingleWrapperDirectoryIfNeeded(at dir: URL, fileManager: FileManager) {
        guard let children = try? fileManager.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let visible = children.filter { $0.lastPathComponent != "__MACOSX" }
        guard visible.count == 1,
              let only = visible.first,
              (try? only.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
              only.lastPathComponent.lowercased() != "www" else {
            return
        }
        guard let inner = try? fileManager.contentsOfDirectory(at: only, includingPropertiesForKeys: nil) else { return }
        for item in inner {
            let dest = dir.appendingPathComponent(item.lastPathComponent)
            try? fileManager.moveItem(at: item, to: dest)
        }
        try? fileManager.removeItem(at: only)
        let macosx = dir.appendingPathComponent("__MACOSX")
        if fileManager.fileExists(atPath: macosx.path) {
            try? fileManager.removeItem(at: macosx)
        }
    }

    private static func sanitizeFolderName(_ raw: String) -> String {
        let cleaned = raw.replacingOccurrences(of: #"[/:\\?%*|\"<>]"#, with: "_", options: .regularExpression)
        return cleaned.isEmpty ? "Game" : String(cleaned.prefix(80))
    }

    private static func uniqueDestination(named name: String, in parent: URL) -> URL {
        let fm = FileManager.default
        var candidate = parent.appendingPathComponent(name, isDirectory: true)
        var idx = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = parent.appendingPathComponent("\(name) (\(idx))", isDirectory: true)
            idx += 1
        }
        return candidate
    }
}
