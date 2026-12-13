// 引擎依赖表（下载 URL）。全新安装没有本地 manifest，URL 只能从 registry 来，所以安装时由本表生成 manifest。
// 数据逐条照抄上游 registry 的 dependencies 段，不是从行为反推的。tyrano 没有依赖：复用 nwjs 的运行时。
import Foundation

public enum EngineDependencies {

    /// 可启动引擎的依赖表（按 folder 索引）。顺序即依赖声明顺序：mkxpz 本体在前，RTP / kawariki / soundfont 在后，
    /// 用户看到进度条先动主二进制，而不是先下 244MB 的 RTP 却不知道在装什么。
    public static func dependencies(for engine: String) -> [(name: String, spec: DependencySpec)] {
        switch WineRuntime.canonicalEngine(engine) {
        case "wine":
            return [
                ("wine", DependencySpec(builds: ["universal": DependencyBuild(
                    link: "https://github.com/Sikarugir-App/Engines/releases/download/v1.0/WS12WineSikarugir10.0_8.tar.xz",
                    unzip: true,
                    sha256: "2a6bcf2a3bf13cddf825599b6bc1e3659cbf71e1282c6d77141a92f6ac8d4c68")])),
                ("frameworks", DependencySpec(builds: ["universal": DependencyBuild(
                    link: "https://github.com/Sikarugir-App/Template/releases/download/v1.0/Template-1.0.29.tar.xz",
                    unzip: true,
                    sha256: "3604e2b9cecca69d8251d4e6104bff509e754b39e3b9d0bfb6b8c96294f505f4")])),
                ("dxmt", DependencySpec(builds: ["universal": DependencyBuild(
                    link: "https://github.com/3Shain/dxmt/releases/download/v0.80/dxmt-v0.80-builtin.tar.gz",
                    unzip: true,
                    sha256: "8f260e36b5739e68f3bad613381441385c4dc7b85b78ba8de653d5a6a264529d")])),
            ]
        // NW.js（MV / MZ）。分架构包：arm64 与 x86_64 是两个完全不同的下载。
        // 版本目录名带 v（`version/v0.106.1`），落成 `deps/version/v0.106.1/`。
        case "nwjs":
            return [
                ("version/v0.106.1", .split(
                    arm64: "https://dl.nwjs.io/v0.106.1/nwjs-sdk-v0.106.1-osx-arm64.zip",
                    x86_64: "https://dl.nwjs.io/v0.106.1/nwjs-sdk-v0.106.1-osx-x64.zip")),
            ]

        // mkxp-z（XP / VX / VX Ace）。四个依赖，顺序就是这里写的顺序。
        // soundfont 的 `unzip: false`：它是裸的 .sf2 文件，不是压缩包。
        case "mkxpz":
            return [
                ("mkxpz", .universal(
                    "https://github.com/m5kro/mkxp-z/releases/download/launcher/Z-universal.zip")),
                ("RTP", .universal(
                    "https://github.com/m5kro/mkxp-z/releases/download/launcher/RTP.zip")),
                ("kawariki", .universal(
                    "https://github.com/m5kro/mkxp-z/releases/download/launcher/kawariki.zip")),
                ("soundfont", .universal(
                    "https://github.com/mmontag/chip-player-js/raw/refs/heads/master/soundfonts/gmgsx-plus.sf2",
                    unzip: false)),
            ]

        // EasyRPG（2000 / 2003）。`soundfont` 是 optional：它的站有 Cloudflare 人机验证，程序化请求恒 403。
        // 可容忍失败的依赖不该让整个安装失败。
        case "easyrpg":
            return [
                ("player", .universal(
                    "https://ci.easyrpg.org/downloads/macos/EasyRPG-Player-macos.app.zip")),
                ("soundfont", .universal(
                    "https://musical-artifacts.com/artifacts/841/GMGSx.SF2",
                    unzip: false, optional: true)),
            ]

        case "renpy":
            return [
                ("renpy", .universal("https://www.renpy.org/dl/8.5.2/renpy-8.5.2-sdk.zip")),
            ]

        // TyranoScript 复用 NW.js 运行时。
        case "tyrano":
            return []

        case "kirikiri":
            return [
                ("krkrsdl2", .universal(
                    "https://github.com/krkrsdl2/krkrsdl2/releases/download/latest/krkrsdl2-macos.zip")),
            ]

        // 自托管 arm64 ONSyuri（含 @loader_path/lib dylib 与 sdl2-compat 运行时 dlopen 的 libSDL3）。
        case "nscripter":
            return [
                ("onsyuri", DependencySpec(builds: ["universal": DependencyBuild(
                    link: "https://github.com/Yometenma/Tsumigeya/releases/download/deps-onsyuri-0.7.7/onsyuri-macos-arm64.tar.gz",
                    unzip: true,
                    sha256: "c9cd731e85d159d02d5cc94f42ea99e833c350b75b5c01e169fce501c10a6f4b")])),
            ]

        // Siglus（siglus_rs）。分架构包，app 名里带架构后缀（`Siglus-arm64.app` / `Siglus-x86_64.app`），
        // 所以 `BinaryPaths.siglusBinary` 要扫目录，不能写死名字。
        case "siglus":
            return [
                ("siglus_rs", .split(
                    arm64: "https://github.com/xmoezzz/siglus_rs/releases/download/pre-release/siglus-macos-arm64.app.tar.gz",
                    x86_64: "https://github.com/xmoezzz/siglus_rs/releases/download/pre-release/siglus-macos-x86_64.app.tar.gz")),
            ]

        case "godot":
            return [
                ("godot", .universal(
                    "https://github.com/godotengine/godot-builds/releases/download/4.6.1-stable/Godot_v4.6.1-stable_macos.universal.zip")),
            ]

        default:
            return []
        }
    }

    // MARK: - NW.js 的额外版本

    /// 一个可选装到 NW.js 的运行时版本。NW.js 的行为随版本变化很大，老游戏可能需要老运行时。
    /// 候选表只放 `osx-arm64` 原生包：纯 x64 的老版本（v0.72.0 / v0.60.0）进程能起来但根本没有窗口，
    /// 装上去只会让用户以为启动器坏了。
    /// `verified` 是「窗口能否真的出现」的实测标记，不是「URL 能不能下载」：能下载不等于能用，
    /// UI 要如实显示这个区别。换版本也解决不了清单校验问题（v0.90.0 照样报 name 缺失），
    /// 清单类问题一律交给 `NwjsAppShim`。
    public struct NwjsRuntimeChoice: Sendable, Equatable {
        public let version: String
        public let hasArm64: Bool
        public let hasX64: Bool
        /// 是否在这台机器（macOS 26 / arm64）上实测能开出游戏窗口。
        public let verified: Bool

        public init(version: String, hasArm64: Bool, hasX64: Bool, verified: Bool) {
            self.version = version
            self.hasArm64 = hasArm64
            self.hasX64 = hasX64
            self.verified = verified
        }

        /// 这台机器上装这个版本，需要 Rosetta 2 吗。
        public func needsRosetta(arch: String) -> Bool {
            arch == "arm64" && !hasArm64
        }
    }

    /// 可选的 NW.js 版本，顺序即界面顺序，新的在前。
    public static let nwjsRuntimeChoices: [NwjsRuntimeChoice] = [
        NwjsRuntimeChoice(version: "v0.106.1", hasArm64: true, hasX64: true, verified: true),
        NwjsRuntimeChoice(version: "v0.100.0", hasArm64: true, hasX64: true, verified: false),
        NwjsRuntimeChoice(version: "v0.90.0", hasArm64: true, hasX64: true, verified: true),
        NwjsRuntimeChoice(version: "v0.80.0", hasArm64: true, hasX64: true, verified: false),
    ]

    /// 某个 NW.js 版本的下载依赖（依赖名 `version/<v>`，落地成 `deps/version/<v>/`）。
    ///
    /// - Returns: `nil` = 不在候选表里（不猜 URL，免得用户装到一个 404 上）
    public static func nwjsDependency(
        forVersion version: String
    ) -> (name: String, spec: DependencySpec)? {
        guard let choice = nwjsRuntimeChoices.first(where: { $0.version == version }) else {
            return nil
        }
        let base = "https://dl.nwjs.io/\(version)/nwjs-sdk-\(version)-osx"
        let spec: DependencySpec
        if choice.hasArm64 {
            spec = .split(arm64: "\(base)-arm64.zip", x86_64: "\(base)-x64.zip")
        } else {
            // 只有 x64：仍然放在 `x86_64` 键下 —— `pickBuild` 在 arm64 机器上
            // 会按 x86_64 回落到这个包（Rosetta 运行），不需要伪造 arch。
            spec = DependencySpec(builds: [
                "x86_64": DependencyBuild(link: "\(base)-x64.zip", unzip: true)
            ])
        }
        return ("version/\(version)", spec)
    }

    /// 按依赖表生成一份 manifest，字段名必须与上游一致：这份 manifest 要能被我方读回，也要能让原版
    /// Xenolauncher 读（modules 目录可能被两边共用）。依赖表从 `dependencies(for:)` 取，
    /// 不从 `definition.dependencies` —— 那个字段在 registry 里是空的。
    public static func buildManifest(for definition: EngineDefinition) -> [String: JSONValue] {
        var deps: [String: JSONValue] = [:]
        for (name, spec) in dependencies(for: definition.folder) {
            var builds: [String: JSONValue] = [:]
            for (arch, build) in spec.builds {
                var value: [String: JSONValue] = ["link": .string(build.link), "unzip": .bool(build.unzip)]
                if let hash = build.sha256 { value["sha256"] = .string(hash) }
                builds[arch] = .object(value)
            }
            var depObj = builds
            if spec.optional { depObj["optional"] = .bool(true) }
            // 只有在明确要拍平（`keepSingleDir`）时才写这个字段，默认是保留单层目录。
            if !spec.keepSingleDir { depObj["keepSingleDir"] = .bool(false) }
            deps[name] = .object(depObj)
        }

        var autodetect: JSONValue = .object([:])
        if let rule = definition.autodetect {
            var obj: [String: JSONValue] = [:]
            if let ext = rule.extensions { obj["extensions"] = .array(ext.map { .string($0) }) }
            if let ext = rule.extension_ { obj["extension"] = .string(ext) }
            if let files = rule.files { obj["files"] = .array(files.map { .string($0) }) }
            if let all = rule.allRequired { obj["all_required"] = .bool(all) }
            autodetect = .object(obj)
        }

        return [
            "name": .string(definition.name),
            "version": .string(definition.folder == "wine" ? "10.0-sikarugir+dxmt-0.80" : "1.0.0"),
            "description": .string("Managed by Tsumigeya."),
            "author": .string(definition.folder == "wine" ? "Wine / Sikarugir / DXMT" : "Tsumigeya"),
            "license": .string(definition.folder == "wine" ? "LGPL-2.1-or-later / MIT" : "GPL-3.0"),
            "autodetect": autodetect,
            "gameArgs": .object(argumentSchema(for: definition.folder)),
            "dependencies": .object(deps),
        ]
    }

    /// 每个引擎写进 manifest 的参数 schema。判据是「这个参数会被启动流程读，或用户已经填过」；
    /// kirikiri / siglus / godot 的启动参数只有游戏目录，没有可填的项，塞默认项会让用户改完发现没用。
    /// 已装 manifest 里的参数不能因为新版本不生成就消失：重装会用这份 schema 重写 manifest，
    /// 少一个键，用户填过的值就没有控件可看。
    static func argumentSchema(for folder: String) -> [String: JSONValue] {
        switch WineRuntime.canonicalEngine(folder) {
        case "wine": return WineRuntime.argumentSchema
        case "nscripter": return ONSRuntime.argumentSchema
        case "easyrpg": return easyrpgSchema
        case "renpy": return renpySchema
        case "mkxpz": return mkxpzSchema
        case "nwjs", "tyrano": return nwjsSchema
        default: return [:]
        }
    }

    /// mkxp-z 的参数 schema。全部会被启动流程读：`MkxpzConfig.resolveRtp` 读 `rgssVersion` / `RTP`，
    /// `MkxpzConfig.build` 把其余原样透传进 `mkxp.json`。按已装 manifest 的真实形状补齐，
    /// 否则重装会静默丢掉用户填的全部参数。`preloadScript` 的默认值带 `<dataDir>` 占位符，
    /// 由 `GameArgs.prepare` 在启动时展开。
    static let mkxpzArgOrder: [String] = [
        "rgssVersion", "fullscreen", "mouseControl", "mouseMapMove", "vsync",
        "preferMetalRenderer", "syncToRefreshrate", "frameSkip",
        "defScreenW", "defScreenH", "windowTitle",
        "RTP", "fontSub", "preloadScript", "midiSoundFont",
    ]

    static let mkxpzSchema: [String: JSONValue] = [
        "rgssVersion": .object([
            "type": .string("dropdown"),
            "label": .string("RGSS Version"),
            "default": .string("0"),
            "options": .array([
                .object(["label": .string("Auto (0)"), "value": .string("0")]),
                .object(["label": .string("RGSS1 (XP)"), "value": .string("1")]),
                .object(["label": .string("RGSS2 (VX)"), "value": .string("2")]),
                .object(["label": .string("RGSS3 (VX Ace)"), "value": .string("3")]),
            ]),
        ]),
        "fullscreen": .object([
            "type": .string("boolean"),
            "label": .string("Start in Fullscreen"),
            "default": .bool(false),
        ]),
        "mouseControl": .object([
            "type": .string("boolean"),
            "label": .string("Mouse Control"),
            "default": .bool(false),
        ]),
        "mouseMapMove": .object([
            "type": .string("boolean"),
            "label": .string("Click-to-Move on Map"),
            "default": .bool(true),
        ]),
        "vsync": .object(["type": .string("boolean"), "label": .string("VSync"), "default": .bool(false)]),
        "preferMetalRenderer": .object(["type": .string("boolean"), "label": .string("Prefer Metal Renderer"), "default": .bool(true)]),
        "syncToRefreshrate": .object(["type": .string("boolean"), "label": .string("Sync to Refresh Rate"), "default": .bool(false)]),
        "frameSkip": .object(["type": .string("boolean"), "label": .string("Allow Frame Skip"), "default": .bool(false)]),
        "RTP": .object(["type": .string("array"), "label": .string("RTP / Archives to Add"), "default": .array([])]),
        "windowTitle": .object(["type": .string("string"), "label": .string("Window Title Override"), "default": .string("")]),
        "fontSub": .object(["type": .string("array"), "label": .string("Font Substitutions (Old>New)"), "default": .array([])]),
        "defScreenW": .object(["type": .string("int"), "label": .string("Window Width (0=auto)"), "default": .int(0)]),
        "defScreenH": .object(["type": .string("int"), "label": .string("Window Height (0=auto)"), "default": .int(0)]),
        "preloadScript": .object([
            "type": .string("array"),
            "label": .string("Preload Ruby Scripts"),
            "default": .array([.string("<dataDir>/modules/mkxpz/deps/kawariki/kawariki/preload.rb")]),
        ]),
        "midiSoundFont": .object([
            "type": .string("string"),
            "label": .string("MIDI SoundFont (SF2)"),
            "default": .string("<dataDir>/modules/mkxpz/deps/soundfont/gmgsx-plus.sf2"),
        ]),
    ]

    /// NW.js / Tyrano 的参数 schema。`version` 必须是 `multi-version`：选项来自磁盘上真实存在的版本目录，
    /// 写成普通 text 会让「换 NW.js 版本」失去下拉。`fullscreen` 也是必需的：启动计划一直在读
    /// `gameArgs["fullscreen"]`，manifest 里没有这个键就没有打开全屏的入口。
    static let nwjsSchema: [String: JSONValue] = [
        "version": .object([
            "type": .string("multi-version"),
            "label": .string("NW.js Version"),
            "default": .string(""),
            "version-script": .string("nwjs.js"),
        ]),
        "fullscreen": .object([
            "type": .string("boolean"),
            "label": .string("Start in Fullscreen"),
            "default": .bool(false),
        ]),
    ]

    /// EasyRPG 的参数 schema。这些是已装 manifest 里真实存在的参数，必须继续生成，否则重装后用户填过的值
    /// 没有控件可改。启动计划目前只读 `fullscreen`，其余照传；`soundfontPath` 由安装期探测决定。
    static let easyrpgSchema: [String: JSONValue] = [
        "encoding": .object(["type": .string("string"), "label": .string("Encoding"), "default": .string("")]),
        "language": .object(["type": .string("string"), "label": .string("Language"), "default": .string("")]),
        "rtpPath": .object(["type": .string("string"), "label": .string("Rtp Path"), "default": .string("")]),
        "soundfontPath": .object(["type": .string("string"), "label": .string("Soundfont Path"), "default": .string("")]),
        "vsync": .object(["type": .string("boolean"), "label": .string("Vsync"), "default": .bool(true)]),
        "showFps": .object(["type": .string("boolean"), "label": .string("Show Fps"), "default": .bool(false)]),
        "fullscreen": .object([
            "type": .string("boolean"),
            "label": .string("Start in Fullscreen"),
            "default": .bool(false),
        ]),
        "testPlay": .object([
            "type": .string("boolean"),
            "label": .string("Test Play / Debug Mode (F9)"),
            "default": .bool(false),
        ]),
        "scaling": .object([
            "type": .string("dropdown"),
            "label": .string("Scaling"),
            "default": .string(""),
            "options": .array([
                .object(["label": .string("Engine default"), "value": .string("")]),
                .object(["label": .string("Nearest (fast)"), "value": .string("nearest")]),
                .object(["label": .string("Integer (pixel-perfect)"), "value": .string("integer")]),
                .object(["label": .string("Bilinear (smooth)"), "value": .string("bilinear")]),
            ]),
        ]),
    ]

    /// Ren'Py 的参数 schema。同样是已装 manifest 里的真实参数：`renpyPlan` 目前只传游戏目录，
    /// 但删掉它们会让用户填过的存档目录与启动命令失去控件。
    static let renpySchema: [String: JSONValue] = [
        "savedir": .object([
            "type": .string("string"),
            "label": .string("Save Directory"),
            "default": .string("<dataDir>/renpysaves/"),
        ]),
        "command": .object([
            "type": .string("string"),
            "label": .string("Other Commands"),
            "default": .string(""),
        ]),
    ]
}
