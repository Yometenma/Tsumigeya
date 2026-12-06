// 引擎可执行文件路径的唯一来源。下列拼法照抄实测，不要改：
// `nwjs` → `<data>/modules/nwjs/deps/version/<version>/nwjs-sdk-<version>-osx-<arch>/nwjs.app/Contents/MacOS/nwjs`；
// `mkxpz` → `.../deps/mkxpz/Z-Universal.app/Contents/MacOS/Z-Universal`；
// `easyrpg` → `.../deps/player/EasyRPG Player.app/Contents/MacOS/EasyRPG Player`；
// `renpy` → `.../deps/renpy/renpy.sh` 或 `.../deps/renpy/renpy-<x.y.z>-sdk/renpy.sh`。
// nwjs 的 `<arch>` 由调用方传入，不自己读 `ProcessInfo`：那样单测只能覆盖当前架构。
// 这套路径是 macOS 布局，在 Windows 上跑单测同样返回它 —— 路径计算不 stat 就不会出错。
import Foundation

public enum BinaryPaths {

    /// 模块目录名（与上游 module.js 的约定一致）。
    public static let modulesDirName = "modules"

    /// 9 个可启动引擎的 folder，必须与 `EngineRegistry.launchable` 同源；有测试逐个核对，多一个少一个都会红。
    public static let engineIDs: [String] = [
        "nwjs", "mkxpz", "easyrpg", "renpy",
        "tyrano", "kirikiri", "nscripter", "siglus", "godot", "wine",
    ]

    // MARK: - 基础拼法

    /// `<数据目录>/modules/<引擎>`
    public static func moduleDir(_ dataDir: String, _ engine: String) -> String {
        ((dataDir as NSString).appendingPathComponent(modulesDirName) as NSString)
            .appendingPathComponent(engine)
    }

    /// `<数据目录>/modules/<引擎>/deps[/seg...]`
    public static func depsDir(_ dataDir: String, _ engine: String, _ segments: String...) -> String {
        var result = (moduleDir(dataDir, engine) as NSString).appendingPathComponent("deps")
        for seg in segments {
            result = (result as NSString).appendingPathComponent(seg)
        }
        return result
    }

    // MARK: - NW.js

    /// `nwjs.app/Contents/MacOS/nwjs`。`version` 必须是 deps 下的真实目录名（典型是 `v0.106.1`，带 v）：
    /// 不带 v 的 `0.106.1` 路径不存在，点启动没反应，调用方要先修正成真实目录名。
    public static func nwjsBinary(_ dataDir: String, version: String, arch: String) -> String {
        (((((depsDir(dataDir, "nwjs", "version", version) as NSString)
            .appendingPathComponent("nwjs-sdk-\(version)-osx-\(arch)") as NSString)
            .appendingPathComponent("nwjs.app") as NSString)
            .appendingPathComponent("Contents") as NSString)
            .appendingPathComponent("MacOS") as NSString)
            .appendingPathComponent("nwjs")
    }

    /// `deps/version` ——「有没有装过任何版本」用它判断。
    public static func nwjsVersionsDir(_ dataDir: String) -> String {
        depsDir(dataDir, "nwjs", "version")
    }

    // MARK: - mkxp-z

    /// `Z-Universal.app` 包路径；经 LaunchServices 拉起可获得正常的前台交互调度与帧节拍。
    public static func mkxpzAppBundle(_ dataDir: String) -> String {
        ((depsDir(dataDir, "mkxpz") as NSString)
            .appendingPathComponent("mkxpz") as NSString)
            .appendingPathComponent("Z-Universal.app")
    }

    /// `Z-Universal.app/Contents/MacOS/Z-Universal`
    public static func mkxpzBinary(_ dataDir: String) -> String {
        (((mkxpzAppBundle(dataDir) as NSString)
            .appendingPathComponent("Contents") as NSString)
            .appendingPathComponent("MacOS") as NSString)
            .appendingPathComponent("Z-Universal")
    }

    /// 配置写在这里（`Z-Universal.app/Contents/Game`）。这份 `Z-Universal` 只读这个位置的 `mkxp.json`，
    /// 完全不看 cwd、也不看游戏目录，所以别再把配置写进游戏目录。
    public static func mkxpzConfigDir(_ dataDir: String) -> String {
        ((mkxpzAppBundle(dataDir) as NSString)
            .appendingPathComponent("Contents") as NSString)
            .appendingPathComponent("Game")
    }

    /// `Contents/Game/mkxp.json`
    public static func mkxpzConfigPath(_ dataDir: String) -> String {
        (mkxpzConfigDir(dataDir) as NSString).appendingPathComponent("mkxp.json")
    }

    /// RTP 根（`deps/RTP/RTP`），给定引擎目录。诊断拿到的是 `modulesDir + engine` 拼出的引擎目录，
    /// 不是数据目录本身；两个入口指向同一拼法才谈得上唯一来源，否则诊断说缺、启动却填另一个路径。
    public static func mkxpzRtpRoot(engineDir: String) -> String {
        (((engineDir as NSString).appendingPathComponent("deps") as NSString)
            .appendingPathComponent("RTP") as NSString)
            .appendingPathComponent("RTP")
    }

    /// RTP 目录（`deps/RTP/RTP/<名字>`），给定引擎目录。
    public static func mkxpzRtpDir(engineDir: String, rtpName: String) -> String {
        (mkxpzRtpRoot(engineDir: engineDir) as NSString).appendingPathComponent(rtpName)
    }

    /// RTP 目录，给定数据目录（启动时填 `mkxp.json` 的 RTP 用这个）。
    public static func mkxpzRtpDir(dataDir: String, rtpName: String) -> String {
        mkxpzRtpDir(engineDir: BinaryPaths.moduleDir(dataDir, "mkxpz"), rtpName: rtpName)
    }

    // MARK: - EasyRPG

    /// `EasyRPG Player.app/Contents/MacOS/EasyRPG Player`
    public static func easyrpgBinary(_ dataDir: String) -> String {
        (((((depsDir(dataDir, "easyrpg") as NSString)
            .appendingPathComponent("player") as NSString)
            .appendingPathComponent("EasyRPG Player.app") as NSString)
            .appendingPathComponent("Contents") as NSString)
            .appendingPathComponent("MacOS") as NSString)
            .appendingPathComponent("EasyRPG Player")
    }

    /// 默认音源（`deps/soundfont/GMGSx.SF2`）。用户没设音源时才自动注入，且只在文件真的存在时：
    /// 传一个不存在的路径会让 EasyRPG 启动即报错。
    public static func easyrpgSoundfont(_ dataDir: String) -> String {
        (depsDir(dataDir, "easyrpg", "soundfont") as NSString)
            .appendingPathComponent("GMGSx.SF2")
    }

    // MARK: - Ren'Py

    /// `deps/renpy` 根目录。
    public static func renpyRoot(_ dataDir: String) -> String {
        depsDir(dataDir, "renpy", "renpy")
    }

    /// Ren'Py 的 `renpy.sh`。两种布局都可能有：平铺解开是 `renpy.sh`，带版本目录是
    /// `renpy-<x.y.z>-sdk/renpy.sh`，所以扫目录而不是猜。
    public static func renpySh(
        _ dataDir: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        listDir: (String) -> [String] = { dir in
            (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        }
    ) -> String? {
        let root = renpyRoot(dataDir)

        // ① 平铺
        let flat = (root as NSString).appendingPathComponent("renpy.sh")
        if fileExists(flat) { return flat }

        // ② 带版本目录：找第一个 renpy-*-sdk/renpy.sh
        let entries = listDir(root).sorted()
        for name in entries where name.hasPrefix("renpy-") && name.hasSuffix("-sdk") {
            let candidate = (((root as NSString).appendingPathComponent(name) as NSString)
                .appendingPathComponent("renpy.sh"))
            if fileExists(candidate) { return candidate }
        }
        return nil
    }

    // MARK: - 其余引擎

    /// KiriKiri 的可执行文件（`deps/krkr*/krkrsdl2`）。包 `krkrsdl2-macos.zip` 解开是单个裸二进制。
    /// 依赖名会多一层子目录，所以两种落点都兜住：先扫子目录，再看 deps 根。
    public static func kirikiriBinary(
        _ dataDir: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        listDir: (String) -> [String] = { dir in
            (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        }
    ) -> String? {
        let deps = depsDir(dataDir, "kirikiri")
        return findBareBinary(
            deps: deps, binaryName: "krkrsdl2",
            fileExists: fileExists, listDir: listDir)
    }

    /// NScripter（ONS）的可执行文件（`deps/onsyuri/onsyuri`）。tmkk 的 `onscripter` 是 ppc + i386，
    /// 现代 macOS 直接 bad CPU type；`onscripter-sdl2` 要先外挂 SDL2（缺库时静默挂死），
    /// 且只有 SJIS 转换表（中文必乱码、nt2/nt3 读不出）。所以用 OnscripterYuri，动态库由我方打包成
    /// `@loader_path/lib`。
    public static func nscripterBinary(
        _ dataDir: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        listDir: (String) -> [String] = { dir in
            (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        }
    ) -> String? {
        let deps = depsDir(dataDir, "nscripter")
        return findBareBinary(
            deps: deps, binaryName: "onsyuri",
            fileExists: fileExists, listDir: listDir)
    }

    /// 在 deps 及其子目录里找一个裸二进制（没有 .app 包装的那种）。
    /// 子目录优先：依赖名带子目录时二进制在那里，直接扫根会找不到。
    static func findBareBinary(
        deps: String, binaryName: String,
        fileExists: (String) -> Bool, listDir: (String) -> [String]
    ) -> String? {
        // deps 根（依赖名不带子目录时）。必须排除同名目录：ONS 的依赖名就叫 `onsyuri`，解包后
        // `deps/onsyuri/` 是目录、二进制在 `deps/onsyuri/onsyuri`。只看 `fileExists` 会把目录当二进制返回，
        // 诊断（目录有 x 权限）说「可执行」，启动却报运行时不存在。判据用 `listDir`：对文件返回空。
        let rootCandidate = (deps as NSString).appendingPathComponent(binaryName)
        if fileExists(rootCandidate), listDir(rootCandidate).isEmpty {
            return rootCandidate
        }

        // deps 下每个子目录（依赖名带子目录时）。不能用 `fileExists(sub)` 判它是目录：
        // 注入的 `fileExists` 只回答路径存不存在。拿 `listDir` 试探，能列出就是目录。
        for name in listDir(deps).sorted() where !name.hasPrefix(".") {
            let sub = (deps as NSString).appendingPathComponent(name)
            // listDir 对文件会返回空数组，对目录返回内容 → 内容非空说明是目录
            let entries = listDir(sub)
            guard !entries.isEmpty else { continue }
            let candidate = (sub as NSString).appendingPathComponent(binaryName)
            if fileExists(candidate) { return candidate }
        }
        return nil
    }

    /// Siglus 的可执行文件。包解开是 `Siglus-arm64.app/Contents/MacOS/Siglus`，但落地位置多一层依赖名：
    /// `deps/siglus_rs/Siglus-arm64.app/...`。app 名里带架构后缀（`-arm64` / `-x86_64`），不能写死名字。
    /// 判据：先看 `deps/<依赖名>/` 下，再看 deps 根。找不到 .app 时返回 nil，由调用方报「引擎没装好」。
    public static func siglusBinary(
        _ dataDir: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        listDir: (String) -> [String] = { dir in
            (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        }
    ) -> String? {
        let deps = depsDir(dataDir, "siglus")

        // 两种可能的落点：`deps/siglus_rs/Siglus-*.app`（实测，依赖名当子目录）与 `deps/Siglus-*.app`。
        var searchRoots = [deps]
        var subdirs: [String] = []
        for name in listDir(deps) where name.hasPrefix("siglus") || name.hasPrefix("Siglus") {
            let candidate = (deps as NSString).appendingPathComponent(name)
            subdirs.append(candidate)
        }
        // 子目录优先（实测这才是对的）
        searchRoots = subdirs + [deps]

        for root in searchRoots {
            let apps = listDir(root)
                .filter { $0.hasPrefix("Siglus") && $0.hasSuffix(".app") }
                .sorted()
            guard let app = apps.first else { continue }

            let binary = ((((root as NSString).appendingPathComponent(app) as NSString)
                .appendingPathComponent("Contents") as NSString)
                .appendingPathComponent("MacOS") as NSString)
                .appendingPathComponent("Siglus")
            if fileExists(binary) { return binary }
        }
        return nil
    }

    /// Godot 的可执行文件。包是 `Godot_v4.6.1-stable_macos.universal.zip`（161MB），只验了 HTTP 200 与
    /// content-length，没有真下载解压看结构。官方 mac 包解开应是 `Godot.app/Contents/MacOS/Godot`，
    /// 但版本号在包名里，解开后目录名可能带版本，所以扫目录而不写死名字。
    /// 布局与假设不符时扫描返回 nil，调用方报「引擎没装好」而不是崩。
    public static func godotBinary(
        _ dataDir: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        listDir: (String) -> [String] = { dir in
            (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        }
    ) -> String? {
        let deps = depsDir(dataDir, "godot")

        // 扫 deps 下的 Godot*.app
        let apps = listDir(deps)
            .filter { $0.hasPrefix("Godot") && $0.hasSuffix(".app") }
            .sorted()
        guard let app = apps.first else { return nil }

        // 可执行名可能是 `Godot` 或 `Godot_v4.6.1-stable`（不确定，两个都试）
        let macosDir = (((deps as NSString).appendingPathComponent(app) as NSString)
            .appendingPathComponent("Contents") as NSString)
            .appendingPathComponent("MacOS")
        for name in ["Godot", "godot"] {
            let candidate = (macosDir as NSString).appendingPathComponent(name)
            if fileExists(candidate) { return candidate }
        }
        // 兜底：扫 MacOS 目录下第一个可执行（文件名完全不定时）
        let entries = listDir(macosDir)
            .filter { !$0.hasPrefix(".") }
            .sorted()
        for name in entries {
            let candidate = (macosDir as NSString).appendingPathComponent(name)
            if fileExists(candidate) { return candidate }
        }
        return nil
    }

    // MARK: - 统一的引擎二进制入口

    /// 按引擎名给出可执行文件路径（唯一入口）。返回 nil 表示这个引擎的运行时还没装好或找不到。
    public static func binary(
        for engine: String,
        dataDir: String,
        version: String = "",
        arch: String = "arm64",
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        listDir: (String) -> [String] = { dir in
            (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        }
    ) -> String? {
        switch WineRuntime.canonicalEngine(engine) {
        case "wine":
            let p = WineRuntime.binary(dataDir, fileExists: fileExists)
            return fileExists(p) && fileExists(WineRuntime.server(for: p)) ? p : nil
        case "nwjs", "tyrano":
            let p = nwjsBinary(dataDir, version: version, arch: arch)
            return fileExists(p) ? p : nil
        case "mkxpz":
            let p = mkxpzBinary(dataDir)
            return fileExists(p) ? p : nil
        case "easyrpg":
            let p = easyrpgBinary(dataDir)
            return fileExists(p) ? p : nil
        case "renpy":
            return renpySh(dataDir, fileExists: fileExists, listDir: listDir)
        case "kirikiri":
            return kirikiriBinary(
                dataDir, fileExists: fileExists, listDir: listDir)
        case "nscripter":
            return nscripterBinary(
                dataDir, fileExists: fileExists, listDir: listDir)
        case "siglus":
            return siglusBinary(dataDir, fileExists: fileExists, listDir: listDir)
        case "godot":
            return godotBinary(dataDir, fileExists: fileExists, listDir: listDir)
        default:
            return nil
        }
    }
}
