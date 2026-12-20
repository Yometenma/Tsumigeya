import Foundation
import TsumigeyaCore

enum NativeEngineKind: String, CaseIterable, Sendable, Identifiable {
    case mkxpz
    case onscripter
    case krkrsdl2

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .mkxpz: return "mkxp-z (RPG Maker XP/VX/VA)"
        case .onscripter: return "ONScripter (NScripter)"
        case .krkrsdl2: return "krkrsdl2 (KiriKiri / KAG)"
        }
    }

    var shortName: String {
        switch self {
        case .mkxpz: return "mkxp-z"
        case .onscripter: return "ONScripter"
        case .krkrsdl2: return "krkrsdl2"
        }
    }

    var subtitle: String {
        switch self {
        case .mkxpz: return "RPG Maker XP / VX / VX Ace"
        case .onscripter: return "NScripter / ONScripter"
        case .krkrsdl2: return "KiriKiri / KAG"
        }
    }

    var canonicalEngineID: String {
        switch self {
        case .mkxpz: return "mkxpz"
        case .onscripter: return "nscripter"
        case .krkrsdl2: return "kirikiri"
        }
    }

    var frameworkName: String {
        switch self {
        case .mkxpz: return "MkxpzIOS.xcframework"
        case .onscripter: return "ONScripterIOS.xcframework"
        case .krkrsdl2: return "Krkrsdl2IOS.xcframework"
        }
    }
}

enum IOSPlayMode: Sendable, Equatable {
    case webRPGMaker(edition: String, contentDir: URL, entryHTML: String)
    case webTyrano(contentDir: URL, entryHTML: String, asarURL: URL? = nil)
    case webGenericHTML(contentDir: URL, entryHTML: String)
    case easyRPGWasm(gameDir: URL)
    case renPyWasm(gameDir: URL)
    case godotWasm(gameDir: URL, pack: GodotPackInfo)
    case ruffleWasm(gameDir: URL, swfFile: String)
    case native(NativeEngineKind, gameDir: URL)
    case unavailable(reason: String)

    var isLaunchable: Bool {
        if case .unavailable = self { return false }
        return true
    }

    var badgeText: String {
        switch self {
        case .webRPGMaker(let edition, _, _): return "RPG Maker \(edition)"
        case .webTyrano: return "TyranoScript"
        case .webGenericHTML: return "Web / HTML5"
        case .easyRPGWasm: return "EasyRPG (WASM)"
        case .renPyWasm: return "Ren'Py (WASM)"
        case .godotWasm(_, let pack): return "Godot \(pack.major) (WASM)"
        case .ruffleWasm: return "Ruffle Flash (WASM)"
        case .native(let kind, _): return kind.displayName
        case .unavailable: return L("暂不支持运行")
        }
    }

    var shortBadgeText: String {
        switch self {
        case .webRPGMaker(let edition, _, _): return "RM \(edition)"
        case .webTyrano: return "Tyrano"
        case .webGenericHTML: return "HTML5"
        case .easyRPGWasm: return "EasyRPG"
        case .renPyWasm: return "Ren'Py"
        case .godotWasm(_, let pack): return "Godot \(pack.major)"
        case .ruffleWasm: return "Flash"
        case .native(let kind, _): return kind.shortName
        case .unavailable: return L("仅管理")
        }
    }
}

enum IOSRuntimeRegistry {

    static func resolvePlayMode(for game: GameRecord) -> IOSPlayMode {
        let engine = WineRuntime.canonicalEngine(game.gameEngine)
        let folderPath = DetectPath.gameDirForFiles(game.gamePath)
        let folderURL = URL(fileURLWithPath: folderPath, isDirectory: true)

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folderURL.path, isDirectory: &isDir), isDir.boolValue else {
            return .unavailable(reason: L("游戏目录不存在，可能已被移走或删除。"))
        }

        // 先尝试通过 Core 的 Web 项目探测（RPG Maker MV/MZ、Tyrano）
        if let project = try? AssistanceProject.detect(folder: folderURL.path) {
            let entryName = project.page.lastPathComponent
            switch project.engine {
            case .rpgMaker:
                return .webRPGMaker(edition: project.edition, contentDir: project.content, entryHTML: entryName)
            case .tyrano:
                return .webTyrano(contentDir: project.content, entryHTML: entryName)
            case .webGeneric:
                return .webGenericHTML(contentDir: project.content, entryHTML: entryName)
            default:
                break
            }
        }

        switch engine {
        case "nwjs":
            if let entry = findHTMLIndex(in: folderURL) {
                return .webRPGMaker(edition: "MV/MZ", contentDir: entry.dir, entryHTML: entry.file)
            }
            return .unavailable(reason: L("未在目录中找到 index.html，无法以 Web 方式启动 RPG Maker MV/MZ。"))

        case "tyrano":
            if let entry = findHTMLIndex(in: folderURL) {
                return .webTyrano(contentDir: entry.dir, entryHTML: entry.file)
            }
            if let asar = findTyranoAsar(in: folderURL) {
                return .webTyrano(contentDir: folderURL, entryHTML: asar.entryHTML, asarURL: asar.asarURL)
            }
            return .unavailable(reason: L("未找到 Tyrano 的 index.html 或有效的 app.asar 归档。"))

        case "easyrpg":
            return .easyRPGWasm(gameDir: folderURL)

        case "mkxpz":
            if NativeRuntimeBridge.isLinked(.mkxpz) {
                return .native(.mkxpz, gameDir: folderURL)
            }
            return .unavailable(reason: L("当前安装包暂未内置 %@ 运行时。", NativeEngineKind.mkxpz.frameworkName))

        case "nscripter":
            if NativeRuntimeBridge.isLinked(.onscripter) {
                return .native(.onscripter, gameDir: folderURL)
            }
            return .unavailable(reason: L("当前安装包暂未内置 %@ 运行时。", NativeEngineKind.onscripter.frameworkName))

        case "renpy":
            if let entry = findHTMLIndex(in: folderURL) {
                return .webGenericHTML(contentDir: entry.dir, entryHTML: entry.file)
            }
            var gameSubdirIsDir: ObjCBool = false
            let gameSubdir = folderURL.appendingPathComponent("game", isDirectory: true)
            if FileManager.default.fileExists(atPath: gameSubdir.path, isDirectory: &gameSubdirIsDir),
               gameSubdirIsDir.boolValue {
                return .renPyWasm(gameDir: folderURL)
            }
            return .unavailable(reason: L("未在 Ren'Py 目录中找到 index.html 或 game 文件夹。"))

        case "godot":
            if let entry = findHTMLIndex(in: folderURL) {
                return .webGenericHTML(contentDir: entry.dir, entryHTML: entry.file)
            }
            if let pack = GodotWebRuntimeManager.detectPack(in: folderURL) {
                return .godotWasm(gameDir: folderURL, pack: pack)
            }
            return .unavailable(reason: L("未在 Godot 目录中找到 index.html 或有效的 .pck 游戏包。"))

        case "wine":
            if let asar = findTyranoAsar(in: folderURL) {
                return .webTyrano(contentDir: folderURL, entryHTML: asar.entryHTML, asarURL: asar.asarURL)
            }
            if let pack = GodotWebRuntimeManager.detectPack(in: folderURL) {
                return .godotWasm(gameDir: folderURL, pack: pack)
            }
            if let swf = RuffleWebRuntimeManager.detectSWF(in: folderURL, preferredFile: game.gamePath) {
                return .ruffleWasm(gameDir: folderURL, swfFile: swf)
            }
            return .unavailable(reason: L("iOS 系统限制无法运行 Wine / Windows 可执行文件；仍可在游戏库管理元数据与存档备份。"))

        case "ruffle":
            if let swf = RuffleWebRuntimeManager.detectSWF(in: folderURL, preferredFile: game.gamePath) {
                return .ruffleWasm(gameDir: folderURL, swfFile: swf)
            }
            return .unavailable(reason: L("未在目录中找到可运行的 .swf Flash 文件。"))

        case "kirikiri":
            if NativeRuntimeBridge.isLinked(.krkrsdl2) {
                return .native(.krkrsdl2, gameDir: folderURL)
            }
            return .unavailable(reason: L("当前安装包暂未内置 %@ 运行时。", NativeEngineKind.krkrsdl2.frameworkName))

        case "siglus":
            return .unavailable(reason: L("iOS 暂不支持原生运行 %@ 引擎；仍可在游戏库管理作品信息与存档备份。", EngineRegistry.find(folder: engine)?.name ?? engine))

        default:
            if let entry = findHTMLIndex(in: folderURL) {
                return .webGenericHTML(contentDir: entry.dir, entryHTML: entry.file)
            }
            if let asar = findTyranoAsar(in: folderURL) {
                return .webTyrano(contentDir: folderURL, entryHTML: asar.entryHTML, asarURL: asar.asarURL)
            }
            if let swf = RuffleWebRuntimeManager.detectSWF(in: folderURL, preferredFile: game.gamePath) {
                return .ruffleWasm(gameDir: folderURL, swfFile: swf)
            }
            return .unavailable(reason: L("未能识别为 iOS 可运行的引擎。"))
        }
    }

    static func findTyranoAsar(in root: URL) -> (asarURL: URL, entryHTML: String)? {
        guard let asarURL = AsarArchive.locateAppAsar(in: root),
              let archive = try? AsarArchive.inspect(at: asarURL),
              archive.isTyranoArchive else {
            return nil
        }
        if let entry = archive.entry(for: "index.html"), !entry.isDirectory, !entry.isSymlink {
            return (asarURL, entry.path)
        }
        if let entry = archive.entries.first(where: {
            !$0.isDirectory && !$0.isSymlink && $0.path.lowercased() == "index.html"
        }) {
            return (asarURL, entry.path)
        }
        return nil
    }

    static func findHTMLIndex(in root: URL) -> (dir: URL, file: String)? {
        let fm = FileManager.default
        let candidates = [
            root.appendingPathComponent("www/index.html"),
            root.appendingPathComponent("index.html"),
            root.appendingPathComponent("resources/app/index.html"),
        ]
        for url in candidates where fm.fileExists(atPath: url.path) {
            return (url.deletingLastPathComponent(), url.lastPathComponent)
        }
        return nil
    }
}
