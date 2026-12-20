// 启动计划（纯数据 + 一个可选前置动作）。
// 不碰游戏文件：上游 launcher 里除 exec 之外的附加功能（塞作弊文件、改写 js/main.js、
// 改 package.json 的 chromium-args、改取色函数）一律不做。
// 用 args 数组而不是拼命令行字符串：`Process.arguments` 天然处理空格、中文与引号。
// 进程必须能脱离启动器存活：父进程退出后子进程继续跑，所以 stdio 全部接 nullDevice。
import Foundation

/// 一次启动的上下文。
public struct LaunchContext: Sendable {
    /// 游戏根目录（已解析成绝对路径；gamePath 是文件时取它的父目录）。
    public let folder: String
    /// 用户的原始 gamePath（可能是文件夹里的某个 exe）。
    public let gamePath: String
    /// 引擎参数（版本值已修正成真实目录名）。
    public let gameArgs: [String: JSONValue]
    /// 游戏标题（Ren'Py 拿它当存档目录名）。
    public let gameTitle: String
    public let gameID: String
    /// 数据目录（引擎模块所在处）。
    public let dataDir: String
    /// 架构（`arm64` / `x64`）。由调用方传，不自己读（单测要覆盖两种）。
    public let arch: String
    /// 全局 Wine 后端配置（内置托管 / 本机 CrossOver / 自定义外部路径）。
    public let wineBackendConfiguration: WineBackendConfiguration

    public init(
        folder: String, gamePath: String, gameArgs: [String: JSONValue],
        gameTitle: String, dataDir: String, arch: String, gameID: String = "",
        wineBackendConfiguration: WineBackendConfiguration = WineBackendConfiguration()
    ) {
        self.folder = folder
        self.gamePath = gamePath
        self.gameArgs = gameArgs
        self.gameTitle = gameTitle
        self.gameID = gameID
        self.dataDir = dataDir
        self.arch = arch
        self.wineBackendConfiguration = wineBackendConfiguration
    }
}

/// 一个引擎的「怎么启动」描述。
public struct LaunchPlan: Sendable {
    /// 要执行的二进制绝对路径。
    public let binary: String
    /// 参数数组（不拼命令行字符串）。
    public let args: [String]
    /// 工作目录（默认取游戏目录）。
    public let cwd: String?
    /// 哪个引擎（诊断与日志用）。
    public let engine: String
    public let environment: [String: String]
    /// 可选 `.app` 包路径；设置后生产启动走 LaunchServices（`NSWorkspace`）而非裸子进程，
    /// 避免 macOS 对未注册 GUI 子进程施加后台定时器合并导致周期性掉帧。
    public let appBundlePath: String?
    /// Wine 启动选项；`Launcher` 在实际启动前据此幂等生成配置注册表（只读诊断不写盘）。
    public let wineOptions: WineLaunchOptions?

    public init(
        binary: String,
        args: [String],
        cwd: String? = nil,
        engine: String,
        environment: [String: String] = [:],
        appBundlePath: String? = nil,
        wineOptions: WineLaunchOptions? = nil
    ) {
        self.binary = binary
        self.args = args
        self.cwd = cwd
        self.engine = engine
        self.environment = environment
        self.appBundlePath = appBundlePath
        self.wineOptions = wineOptions
    }
}

/// 启动失败的原因分类。
/// `ENOENT` 有两种含义必须分开，否则文案会误导用户去重装引擎：binary 不存在 →
/// `.engineBinaryMissing`；cwd 不存在 → `.gameFolderMissing`。判据是先查 cwd 再查 binary，
/// 反过来会把「游戏目录被删」误报成「引擎没装」。
/// 必须实现 `Error`：`Result` 的 Failure 要求它。这里仍用返回值表达预期内的失败，
/// 有诊断失败时返回结构化结果而不抛。
public enum LaunchFailure: Error, Sendable, Equatable {
    case engineBinaryMissing(binary: String)
    case gameFolderMissing(folder: String)
    case notExecutable(binary: String)
    case unsupportedEngine(engine: String)
    case spawnFailed(message: String)

    /// 给人看的中文说明（UI 直接显示）。
    public var message: String {
        switch self {
        case .engineBinaryMissing(let b):
            return String(format: L10n.string("引擎运行时不存在：%@\n去「引擎管理」页安装或修复这个引擎。"), "\(b)")
        case .gameFolderMissing(let f):
            return String(format: L10n.string("游戏目录不存在：%@\n游戏可能被移动或删除了，请重新添加。"), "\(f)")
        case .notExecutable(let b):
            return String(format: L10n.string("引擎运行时没有执行权限：%@\n试着重装这个引擎。"), "\(b)")
        case .unsupportedEngine(let e):
            return String(format: L10n.string("引擎「%@」的运行时路径还没实现（P2 阶段只支持已装过的 4 个）。"), "\(e)")
        case .spawnFailed(let m):
            return String(format: L10n.string("启动失败：%@"), "\(m)")
        }
    }
}

/// 启动计划构造器。
public enum LaunchPlanner {

    /// 为某个引擎构造启动方案。
    ///
    /// - Parameters:
    ///   - fileExists: 注入用（单测传假实现）
    ///   - listDir: 注入用（siglus / godot 要扫目录找 .app）
    public static func plan(
        engine: String,
        context ctx: LaunchContext,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        listDir: (String) -> [String] = { dir in
            (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        },
        readFile: (String) -> Data? = { path in
            try? Data(contentsOf: URL(fileURLWithPath: path))
        },
        performPreparation: Bool = true
    ) -> Result<LaunchPlan, LaunchFailure> {

        switch WineRuntime.canonicalEngine(engine) {
        case "wine":
            return WineRuntime.plan(
                ctx, fileExists: fileExists, listDir: listDir,
                performPreparation: performPreparation)
        case "nwjs", "tyrano":
            return nwjsPlan(
                ctx, engine: engine, fileExists: fileExists,
                performPreparation: performPreparation)
        case "mkxpz":
            return mkxpzPlan(ctx, fileExists: fileExists, performPreparation: performPreparation)
        case "easyrpg":
            return easyrpgPlan(ctx, fileExists: fileExists)
        case "renpy":
            return renpyPlan(ctx, fileExists: fileExists)
        // ONS 需要读游戏目录里的脚本判编码，不能走「只传目录」的通用方案
        case "nscripter":
            return nscripterPlan(
                ctx, fileExists: fileExists, listDir: listDir, readFile: readFile,
                performPreparation: performPreparation)
        case "kirikiri", "siglus", "godot":
            return genericPlan(
                ctx, engine: engine, fileExists: fileExists, listDir: listDir)
        default:
            return .failure(.unsupportedEngine(engine: engine))
        }
    }

    // MARK: - 其余四个引擎

    /// KiriKiri / NScripter / Siglus / Godot 的通用启动方案：参数都是「游戏目录」，
    /// 二进制位置各自不同（见 `BinaryPaths` 各函数的注释）。
    /// 这几个引擎没有已装样本可验，启动参数沿用各自 CLI 的通用约定。
    static func genericPlan(
        _ ctx: LaunchContext, engine: String,
        fileExists: (String) -> Bool, listDir: (String) -> [String]
    ) -> Result<LaunchPlan, LaunchFailure> {
        let version = ctx.gameArgs["version"]?.stringValue ?? ""
        guard let binary = BinaryPaths.binary(
            for: engine, dataDir: ctx.dataDir, version: version, arch: ctx.arch,
            fileExists: fileExists, listDir: listDir) else {
            // 找不到二进制 → 明确报「运行时不存在」，而不是猜一个路径
            return .failure(.engineBinaryMissing(
                binary: String(format: L10n.string("%@/deps/<未找到>"), "\(BinaryPaths.moduleDir(ctx.dataDir, engine))")))
        }

        // 参数：游戏目录（这四个引擎都是 `播放器 <游戏目录>` 的形式）
        let args = [ctx.folder]
        return .success(LaunchPlan(
            binary: binary, args: args, cwd: ctx.folder, engine: engine))
    }

    // MARK: - NScripter（ONSyuri）

    /// ONS 的启动方案，不能与 KiriKiri / Siglus / Godot 共用 genericPlan：
    /// 目录必须显式给 `-r`（ONScripter 没有位置参数，裸目录会被忽略）；编码不给 `--enc`
    /// 会落到 ONSyuri 的默认 gbk，日文原版直接乱码；没有 `default.ttf` 时画不出字。
    /// ONS 内部用 `fopen` 拼路径，日文目录名会因 ANSI 代码页解析失败而找不到脚本：
    /// 需要时在 `/tmp` 下建 ASCII 符号链接，`-r` 与 cwd 都用别名，链接仍指向真实目录，
    /// 存档也落回真实目录。
    static func nscripterPlan(
        _ ctx: LaunchContext,
        fileExists: (String) -> Bool,
        listDir: (String) -> [String],
        readFile: (String) -> Data?,
        performPreparation: Bool = true
    ) -> Result<LaunchPlan, LaunchFailure> {
        let version = ctx.gameArgs["version"]?.stringValue ?? ""
        guard let binary = BinaryPaths.binary(
            for: "nscripter", dataDir: ctx.dataDir, version: version, arch: ctx.arch,
            fileExists: fileExists, listDir: listDir) else {
            return .failure(.engineBinaryMissing(
                binary: String(format: L10n.string("%@/deps/<未找到>"),
                               BinaryPaths.moduleDir(ctx.dataDir, "nscripter"))))
        }

        // 诊断（performPreparation=false）不能建链接，否则「只看一眼」也留垃圾
        var gameFolder = ctx.folder
        if performPreparation, AsciiAlias.needsAsciiAlias(gameFolder) {
            if let alias = try? AsciiAlias.ensureAlias(for: gameFolder) {
                gameFolder = alias
            }
        }

        var args: [String] = ["-r", gameFolder]

        // 编码：auto 也要解析成具体值（ONSyuri 的默认值是 gbk，不能借给它）
        let encoding = ONSRuntime.resolveEncoding(
            gameArgs: ctx.gameArgs, folder: gameFolder, readFile: readFile)
        if let flag = encoding.flag {
            args.append("--enc:\(flag)")
        }

        // 字体：游戏自带 default.ttf 就不用传（cwd 就是游戏目录）
        if let font = ONSRuntime.fontArgument(folder: gameFolder, fileExists: fileExists) {
            args.append(contentsOf: ["-f", font])
        }

        if ctx.gameArgs["fullscreen"]?.boolValue == true {
            args.append("--fullscreen")
        }

        return .success(LaunchPlan(
            binary: binary, args: args, cwd: gameFolder, engine: "nscripter"))
    }

    // MARK: - NW.js

    /// NW.js / Tyrano 的启动方案：参数是 app 目录，cwd 保持游戏目录。
    /// package.json 兼容层只补 `name`（nw.js 按 Chrome 扩展校验，name 非法直接拒绝加载，
    /// 进程活着却没有窗口），`main` 等其余字段原样保留，游戏文件一个字节都不改：
    /// 兼容目录建在数据目录里，用符号链接指回游戏目录（见 `NwjsAppShim`）。
    /// 诊断（`performPreparation: false`）只回报会用哪个目录，不产物。
    static func nwjsPlan(
        _ ctx: LaunchContext, engine: String, fileExists: (String) -> Bool,
        performPreparation: Bool = true
    ) -> Result<LaunchPlan, LaunchFailure> {
        let version = ctx.gameArgs["version"]?.stringValue ?? ""
        let binary = BinaryPaths.nwjsBinary(ctx.dataDir, version: version, arch: ctx.arch)

        guard fileExists(binary) else {
            return .failure(.engineBinaryMissing(binary: binary))
        }

        var appFolder = ctx.folder
        if engine == "tyrano", NwjsAppShim.isTyranoAsarGame(folder: ctx.folder) {
            if performPreparation {
                guard let shim = NwjsAppShim.ensureAsarApp(dataDir: ctx.dataDir, folder: ctx.folder) else {
                    return .failure(.spawnFailed(message: L10n.string("准备 Tyrano ASAR 启动缓存失败，请确认 resources/app.asar 完整可读。")))
                }
                appFolder = shim
            } else {
                appFolder = NwjsAppShim.appDir(dataDir: ctx.dataDir, folder: ctx.folder)
            }
        } else if NwjsAppShim.requiresRepair(folder: ctx.folder) {
            if performPreparation {
                if let shim = NwjsAppShim.ensure(dataDir: ctx.dataDir, folder: ctx.folder) {
                    appFolder = shim
                }
            } else {
                appFolder = NwjsAppShim.appDir(dataDir: ctx.dataDir, folder: ctx.folder)
            }
        }

        var args: [String] = [appFolder]
        if ctx.gameArgs["fullscreen"]?.boolValue == true {
            args.append("--start-fullscreen")   // 放在游戏目录之后
        }
        return .success(LaunchPlan(binary: binary, args: args, cwd: ctx.folder, engine: engine))
    }

    // MARK: - mkxp-z

    /// mkxp-z 的启动方案：不接受命令行参数，一切配置走 app 包内的 `mkxp.json`；
    /// 不传 cwd（这份二进制不看 cwd，传了只会让配置位置更难判）。
    /// 启动前三步顺序固定：① 修 Game.ini 的 Title ② 建 ASCII 符号链接 ③ 写配置到 app 包内。
    /// 反了会坏：先写配置再修 Title → ini 读不出仍回落 RGSS 1；先写配置再建链接 → 配置里是
    /// 中文路径，直接 `Unknown encoding`。
    static func mkxpzPlan(
        _ ctx: LaunchContext, fileExists: (String) -> Bool,
        performPreparation: Bool = true
    ) -> Result<LaunchPlan, LaunchFailure> {
        let binary = BinaryPaths.mkxpzBinary(ctx.dataDir)
        guard fileExists(binary) else {
            return .failure(.engineBinaryMissing(binary: binary))
        }

        let mouseEnabled = ctx.gameArgs["mouseControl"]?.boolValue == true
        let mapMoveEnabled = ctx.gameArgs["mouseMapMove"]?.boolValue ?? true
        var env: [String: String] = [:]
        if mouseEnabled {
            env[MkxpzMouseControl.mapMoveEnvKey] = mapMoveEnabled ? "1" : "0"
        }

        // 诊断只检查可行性，不能改写 Game.ini、创建别名或覆盖 app 内配置。
        if performPreparation {
            // ① 修 Title：删掉 ini 也照样能跑，失败只记不拦
            let iniWarning = MkxpzConfig.sanitizeGameIniTitle(gameDir: ctx.folder)
            if let iniWarning {
                FileHandle.standardError.write(
                    String(format: L10n.string("[tsumigeya] Game.ini Title 修正跳过：%@\n"), "\(iniWarning)").data(using: .utf8)!)
            }

            var gameFolder = ctx.folder
            if AsciiAlias.needsAsciiAlias(gameFolder) {
                if let alias = try? AsciiAlias.ensureAlias(for: gameFolder) {
                    gameFolder = alias
                }
            }

            // ③ 写配置到 app 包内
            let configPath = BinaryPaths.mkxpzConfigPath(ctx.dataDir)
            let rtp = MkxpzConfig.resolveRtp(context: ctx)
            var config = MkxpzConfig.build(
                context: ctx, folder: gameFolder,
                rgssVersion: rtp.rgssVersion, rtpDirs: rtp.rtpDirs)
            let existingPreloads = config["preloadScript"]?.arrayValue
                ?? config["preloadScript"]?.stringValue.map { [.string($0)] }
                ?? []
            var preloads = existingPreloads
            if MkxpzCompat.usesKawariki(preloads),
               let compatPath = try? MkxpzCompat.ensureScript(dataDir: ctx.dataDir) {
                preloads = MkxpzCompat.injectIntoPreload(preloads, compatPath: compatPath)
            }
            if mouseEnabled {
                if let mousePath = try? MkxpzMouseControl.ensureScript(dataDir: ctx.dataDir) {
                    preloads = MkxpzMouseControl.injectIntoPreload(preloads, mousePath: mousePath)
                }
            } else {
                preloads = MkxpzMouseControl.stripFromPreload(preloads)
            }
            if !preloads.isEmpty || config["preloadScript"] != nil {
                config["preloadScript"] = .array(preloads)
            }
            do {
                if let _ = try NativeAssistance.preload(for: ctx.folder) {
                    let preload = URL(fileURLWithPath: gameFolder).appendingPathComponent(".tsumigeya-assist/rgss.rb").path
                    let prior = config["preloadScript"]?.arrayValue ?? config["preloadScript"]?.stringValue.map { [.string($0)] } ?? []
                    config["preloadScript"] = .array(prior.filter { $0.stringValue != preload } + [.string(preload)])
                    if let fonts = try NativeAssistance.translationFontRoot(for: ctx.folder, dataDir: ctx.dataDir) {
                        let rtps = config["RTP"]?.arrayValue ?? []
                        config["RTP"] = .array(rtps + [.string(fonts)])
                    }
                }
            } catch { return .failure(.spawnFailed(message: String(format: L10n.string("辅助配置检查失败：%@"), "\(error.localizedDescription)"))) }
            if let writeError = MkxpzConfig.write(config, to: configPath) {
                // 写配置失败 → 不启动：没有配置它必然弹错误框，比不启动更糟。
                return .failure(.spawnFailed(message: String(format: L10n.string("写 mkxp.json 失败：%@"), "\(writeError)")))
            }
        }

        // args 为空、cwd 为 nil；经 Z-Universal.app 包体由 LaunchServices 拉起以保持正常前台帧调度。
        return .success(LaunchPlan(
            binary: binary,
            args: [],
            cwd: nil,
            engine: "mkxpz",
            environment: env,
            appBundlePath: BinaryPaths.mkxpzAppBundle(ctx.dataDir)
        ))
    }

    // MARK: - EasyRPG

    /// EasyRPG 的启动方案：参数是游戏目录，全屏与缩放用官方 man page 的
    /// `--fullscreen` / `--scaling`。
    static func easyrpgPlan(
        _ ctx: LaunchContext, fileExists: (String) -> Bool
    ) -> Result<LaunchPlan, LaunchFailure> {
        let binary = BinaryPaths.easyrpgBinary(ctx.dataDir)
        guard fileExists(binary) else {
            return .failure(.engineBinaryMissing(binary: binary))
        }

        var args: [String] = [ctx.folder]
        if ctx.gameArgs["fullscreen"]?.boolValue == true {
            args.append("--fullscreen")
        }
        if ctx.gameArgs["testPlay"]?.boolValue == true {
            args.append("--test-play")
        }
        // 音源只在文件真的存在时才传，传不存在的路径会让 EasyRPG 启动即报错。
        let soundfont = BinaryPaths.easyrpgSoundfont(ctx.dataDir)
        if fileExists(soundfont) {
            args.append(contentsOf: ["--soundfont", soundfont])
        }
        return .success(LaunchPlan(binary: binary, args: args, cwd: ctx.folder, engine: "easyrpg"))
    }

    // MARK: - Ren'Py

    /// Ren'Py 的启动方案。二进制是 `renpy.sh`（脚本），平铺与带版本目录两种布局都可能。
    static func renpyPlan(
        _ ctx: LaunchContext, fileExists: (String) -> Bool
    ) -> Result<LaunchPlan, LaunchFailure> {
        guard let binary = BinaryPaths.renpySh(ctx.dataDir, fileExists: fileExists) else {
            return .failure(.engineBinaryMissing(
                binary: BinaryPaths.renpyRoot(ctx.dataDir) + "/renpy.sh"))
        }

        // Ren'Py 的用法：renpy.sh <game_folder>
        let args = [ctx.folder]
        return .success(LaunchPlan(binary: binary, args: args, cwd: ctx.folder, engine: "renpy"))
    }
}
