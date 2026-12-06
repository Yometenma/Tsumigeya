import Foundation

/// 启动前的可解释检查结果；只读，不执行准备动作，不启动游戏。
public enum LaunchDiagnosticLevel: Int, Sendable, Equatable, CaseIterable {
    case good = 0
    case notice = 1
    case blocking = 2
}

public struct LaunchDiagnosticItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let level: LaunchDiagnosticLevel
    public let title: String
    public let detail: String
    public let action: String?

    public init(id: String, level: LaunchDiagnosticLevel, title: String,
                detail: String, action: String? = nil) {
        self.id = id
        self.level = level
        self.title = title
        self.detail = detail
        self.action = action
    }
}

public struct LaunchPlanPreview: Sendable, Equatable {
    public let binary: String
    public let arguments: [String]
    public let workingDirectory: String?
    public let engine: String

    public init(plan: LaunchPlan) {
        binary = plan.binary
        arguments = plan.args
        workingDirectory = plan.cwd
        engine = plan.engine
    }
}

public struct LaunchDiagnosis: Sendable, Equatable {
    public let gameID: String
    public let engine: String
    public let folder: String
    public let items: [LaunchDiagnosticItem]
    public let plan: LaunchPlanPreview?

    public init(gameID: String, engine: String, folder: String,
                items: [LaunchDiagnosticItem], plan: LaunchPlanPreview?) {
        self.gameID = gameID
        self.engine = engine
        self.folder = folder
        self.items = items
        self.plan = plan
    }

    public var hasBlockingIssues: Bool {
        items.contains { $0.level == .blocking }
    }

    public var isReady: Bool { !hasBlockingIssues }
}

public enum LaunchDiagnostics {

    /// 检查启动条件。这个入口不会写 Game.ini、符号链接或 mkxp.json。
    public static func inspect(
        game: GameRecord,
        dataDir: String,
        arch: String,
        runningPID: Int32? = nil,
        wineBackendConfiguration: WineBackendConfiguration = WineBackendConfiguration(),
        crossOverAvailable: Bool? = nil,
        isDirectory: (String) -> Bool = { path in
            var directory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &directory)
                && directory.boolValue
        },
        canReadDirectory: (String) -> Bool = { path in
            (try? FileManager.default.contentsOfDirectory(atPath: path)) != nil
        },
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
        listDir: (String) -> [String] = { path in
            (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
        }
    ) -> LaunchDiagnosis {
        let folder = DetectPath.gameDirForFiles(game.gamePath)
        var items: [LaunchDiagnosticItem] = []
        var preview: LaunchPlanPreview?

        func add(_ id: String, _ level: LaunchDiagnosticLevel, _ title: String,
                 _ detail: String, action: String? = nil) {
            items.append(LaunchDiagnosticItem(
                id: id, level: level, title: title, detail: detail, action: action))
        }

        let folderPresent = isDirectory(folder)
        let folderReadable = folderPresent && canReadDirectory(folder)
        if folderPresent {
            if folderReadable {
                add("game-folder", .good, L10n.string("游戏目录存在"), folder)
            } else {
                add("game-folder-readable", .blocking, L10n.string("游戏目录无法读取"), folder,
                    action: L10n.string("检查文件权限，或重新定位到一个可读取的目录。"))
            }
        } else {
            add("game-folder", .blocking, L10n.string("游戏目录不存在"), folder,
                action: L10n.string("确认游戏没有被移动或删除；如果已经移动，请使用“重新定位游戏目录”。"))
        }

        guard let definition = EngineRegistry.find(folder: game.gameEngine) else {
            add("engine-known", .blocking, L10n.string("当前版本不认识这个引擎"), game.gameEngine,
                action: L10n.string("更新启动器，或检查游戏记录中的引擎设置。"))
            return LaunchDiagnosis(gameID: game.id, engine: game.gameEngine,
                                   folder: folder, items: items, plan: nil)
        }

        if definition.launchable {
            add("engine-known", .good, L10n.string("引擎已接入启动流程"), definition.name)
        } else {
            add("engine-launchable", .blocking, L10n.string("这个引擎目前只能识别，不能启动"), definition.name,
                action: L10n.string("请使用对应的 macOS 运行方式，或等待启动器接入该引擎。"))
        }

        var args = GameArgs.prepare(
            userArgs: game.gameArgs, dataDir: dataDir, engine: game.gameEngine)
        if game.gameEngine == "nwjs" || game.gameEngine == "tyrano" {
            if let resolved = NwjsVersion.resolve(
                dataDir: dataDir, current: args["version"]?.stringValue) {
                args["version"] = .string(resolved)
            }
        }

        // nw.js 的清单兼容层（见 NwjsAppShim）：
        // 新版 nw.js 按 Chrome 扩展语义校验 app 清单，老游戏常见字段缺项。
        // 这里只提示，不产物（diagnostics 不写盘）。
        if game.gameEngine == "nwjs" || game.gameEngine == "tyrano" {
            switch NwjsAppShim.manifestStatus(folder: folder) {
            case .nameInvalid:
                add("nwjs-app-shim", .notice, L10n.string("使用兼容启动目录"),
                    L10n.string("这个游戏的 package.json 没有合法的 name，新版 nw.js 会拒绝加载。启动时改用数据目录里的兼容目录，不改动游戏文件，存档位置也不变。"))
            case .unreadable:
                // 解析不了就补不了：不猜，直接把原因说清楚，别让用户对着 nw.js 的弹框猜
                add("nwjs-manifest", .notice, L10n.string("应用清单无法解析"),
                    L10n.string("package.json 不是合法的 JSON（常见原因：残留注释、尾逗号或编码损坏）。nw.js 无法加载这个游戏，需要修正清单或改用能读这份清单的运行时。"))
            case .loose:
                // 我们解析得动，nw.js 的 JSON.parse 不认（典型是尾逗号）
                add("nwjs-manifest-loose", .notice, L10n.string("应用清单格式不规范"),
                    L10n.string("package.json 用了尾逗号之类 nw.js 不接受的写法。启动时改用数据目录里重写成标准 JSON 的兼容清单，不改动游戏文件，存档位置也不变。"))
            case .missing, .ok:
                break
            }
        }

        let context = LaunchContext(
            folder: folder, gamePath: game.gamePath, gameArgs: args,
            gameTitle: game.gameTitle, dataDir: dataDir, arch: arch,
            gameID: game.wineEnvironmentIdentity,
            wineBackendConfiguration: wineBackendConfiguration)
        switch LaunchPlanner.plan(
            engine: game.gameEngine, context: context,
            fileExists: fileExists, listDir: listDir, performPreparation: false
        ) {
        case .failure(let failure):
            add(failureID(failure), .blocking, failureTitle(failure), failureDetail(failure),
                action: failureAction(failure))
        case .success(let launchPlan):
            preview = LaunchPlanPreview(plan: launchPlan)
            if fileExists(launchPlan.binary) {
                if isExecutable(launchPlan.binary) {
                    add("runtime-binary", .good, L10n.string("运行时已找到且可执行"), launchPlan.binary)
                } else {
                    add("runtime-executable", .blocking, L10n.string("运行时没有执行权限"), launchPlan.binary,
                        action: L10n.string("请在「引擎管理」页重装该引擎。"))
                }
            } else {
                add("runtime-binary", .blocking, L10n.string("运行时文件不存在"), launchPlan.binary,
                    action: L10n.string("去「引擎管理」页安装或修复这个引擎。"))
            }
        }

        if game.gameEngine == "wine" {
            let options = (try? WineRuntime.parseOptions(from: args).get()) ?? WineLaunchOptions()
            let backend = WineBackendResolver.resolve(
                dataDir: dataDir,
                configuration: wineBackendConfiguration,
                gameSelection: options.backendSelection,
                fileExists: fileExists
            )
            let prefix = WineRuntime.prefix(
                dataDir: dataDir,
                folder: folder,
                gameID: game.wineEnvironmentIdentity,
                backendID: backend.id
            )
            let backendSourceLabel = options.backendSelection == .default
                ? L10n.string("跟随全局")
                : L10n.string("单游戏覆盖")
            add("wine-backend", backend.isAvailable(fileExists: fileExists) ? .good : .notice,
                L10n.string("当前 Wine 后端"),
                "\(backend.displayName)（\(backendSourceLabel)）\n\(backend.wineBinaryPath)")

            let graphicsLabel: String
            switch backend.kind {
            case .crossover:
                graphicsLabel = L10n.string("CrossOver 默认图形层")
            case .custom:
                graphicsLabel = options.graphicsBackend == .wined3d ? "WineD3D" : L10n.string("外部 Wine 默认")
            case .managed:
                switch options.graphicsBackend {
                case .auto:
                    let hasDXMT = ManagedWineBackend.resolveDXMTPath(
                        in: ManagedWineBackend(dataDir: dataDir).dxmtDepDir,
                        fileExists: fileExists
                    ) != nil
                    graphicsLabel = hasDXMT ? L10n.string("自动（DXMT）") : L10n.string("自动（WineD3D）")
                case .dxmt:
                    graphicsLabel = "DXMT (Metal)"
                case .wined3d:
                    graphicsLabel = "WineD3D"
                }
            }
            let syncLabel: String
            switch options.syncMode {
            case .msync: syncLabel = "msync"
            case .esync: syncLabel = "esync"
            case .off: syncLabel = L10n.string("关闭")
            }
            add("wine-runtime-config", .good, L10n.string("图形与同步配置"),
                String(format: L10n.string("图形后端：%@ · 线程同步：%@"), graphicsLabel, syncLabel))

            let containerInitialized = fileExists(prefix + "/system.reg")
                || isDirectory(WinePrefixManager.driveCPath(for: prefix))
            let containerStatus = containerInitialized
                ? L10n.string("已初始化")
                : L10n.string("尚未初始化（首次启动时自动创建）")
            add("wine-prefix", .notice, L10n.string("独立 Windows 环境"),
                "\(containerStatus)\n\(prefix)")

            let installedRuntimes = WineRuntimePackages.installedRecords(prefix: prefix)
            if !installedRuntimes.isEmpty {
                let names = WineRuntimePackageID.allCases
                    .filter { installedRuntimes[$0] != nil }
                    .map { WineRuntimePackages.package(for: $0).displayName }
                    .joined(separator: "、")
                add("wine-runtimes", .good, L10n.string("已补齐常见 Windows 运行库"), names)
            }
            let logPath = WineRuntime.lastLaunchLogPath(
                dataDir: dataDir,
                folder: folder,
                gameID: game.wineEnvironmentIdentity,
                backendID: backend.id
            )
            if fileExists(logPath) {
                add("wine-last-log", .notice, L10n.string("最近一次启动日志"), logPath,
                    action: L10n.string("游戏闪退或黑屏时可查看此日志定位错误原因。"))
            } else {
                add("wine-last-log", .notice, L10n.string("启动日志路径"),
                    String(format: L10n.string("尚未生成（首次启动后写入 %@）"), logPath))
            }

            let hasD3D12 = folderReadable && WineRuntime.hasD3D12Indicators(
                folder, fileExists: fileExists, listDir: listDir
            )
            let hasCrossOver = crossOverAvailable ?? (CrossOverWineBackend.detect(
                searchPaths: wineBackendConfiguration.crossOverSearchPaths ?? CrossOverWineBackend.defaultSearchPaths(),
                fileExists: fileExists
            ) != nil)
            if hasD3D12 && backend.kind == .managed && hasCrossOver {
                add("wine-d3d12-crossover", .notice, L10n.string("检测到 Direct3D 12 重度 3D 特征"),
                    L10n.string("游戏目录包含 D3D12Core.dll，且本机已安装 CrossOver。"),
                    action: L10n.string("如内置 Wine 运行掉帧或画面异常，可在「启动配置 → Wine 后端」尝试切换到本机 CrossOver（独立容器，互不影响）。"))
            }

            add("wine-compatibility", .notice, L10n.string("Windows 兼容运行"),
                L10n.string("支持通过 Wine 运行 Windows 程序；具体游戏兼容性取决于程序及其依赖，不支持 Windows 专用驱动。首次启动会初始化环境。"))
            if arch == "arm64" && !WineRuntime.rosettaAvailable() {
                add("wine-rosetta", .blocking, L10n.string("需要 Rosetta 2"), L10n.string("此 Wine 运行时使用 Intel 架构。"), action: L10n.string("在「引擎管理」页重新安装 Wine，按提示安装 Rosetta 2。"))
            }
        }
        if let runningPID {
            add("already-running", .notice, L10n.string("游戏已经在运行"), String(format: L10n.string("进程 PID %@"), "\(runningPID)"),
                action: L10n.string("如需重新启动，请先停止当前游戏。"))
        }

        if game.gamePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            add("record-path", .blocking, L10n.string("游戏记录没有路径"), L10n.string("空路径"),
                action: L10n.string("重新添加游戏。"))
        }

        if folderReadable {
            appendHealthItems(
                GameFolderHealthCheck.scan(folder: folder, engine: game.gameEngine),
                add: add)
        }

        return LaunchDiagnosis(gameID: game.id, engine: game.gameEngine,
                               folder: folder, items: items, plan: preview)
    }

    private static func appendHealthItems(
        _ health: GameFolderHealthReport,
        add: (String, LaunchDiagnosticLevel, String, String, String?) -> Void
    ) {
        if health.isHealthy {
            add("folder-health", .good, L10n.string("文件健康与编码检查正常"),
                L10n.string("未发现缺失入口、空损坏脚本、Shift-JIS 乱码文件名或冲突翻译插件。"), nil)
            return
        }

        if let missing = health.missingEntryPath {
            add("game-entry-missing", .blocking, L10n.string("缺少游戏入口文件"),
                L10n.format("未找到入口文件「%@」，启动后可能出现白屏或错误 324。", missing),
                L10n.string("请确认压缩包已完整解压，不要只移动单个 .exe 文件。"))
        }

        if !health.brokenCoreFiles.isEmpty {
            let sample = health.brokenCoreFiles.prefix(4).joined(separator: "、")
            add("game-core-broken", .blocking, L10n.string("核心游戏文件为空或损坏"),
                L10n.format("检测到核心文件为空或全零字节：%@", sample),
                L10n.string("通常是解压中断或磁盘损坏所致，请重新解压原始游戏包。"))
        }

        if !health.mojibakeEntries.isEmpty {
            let preview = health.mojibakeEntries.prefix(4).map { entry -> String in
                if let recovered = entry.recoveredName {
                    return "\(entry.relativePath) → \(recovered)"
                }
                return entry.relativePath
            }.joined(separator: "\n")
            let detail = health.mojibakeEntries.count > 4
                ? L10n.format("发现 %lld 个疑似 Shift-JIS 乱码文件名（显示前 4 项）：\n%@",
                              Int64(health.mojibakeEntries.count), preview)
                : L10n.format("发现 %lld 个疑似 Shift-JIS 乱码文件名：\n%@",
                              Int64(health.mojibakeEntries.count), preview)
            add("mojibake-filenames", .notice, L10n.string("检测到疑似乱码文件名（Shift-JIS）"),
                detail,
                L10n.string("macOS 默认归档工具解压日文 ZIP 易导致文件名乱码并引发缺图或崩溃；建议用 The Unarchiver 或 Keka 指定 Shift-JIS 编码重新解压。"))
        }

        if !health.emptyScriptFiles.isEmpty {
            let preview = health.emptyScriptFiles.prefix(4).joined(separator: "、")
            let detail = health.emptyScriptFiles.count > 4
                ? L10n.format("发现 %lld 个空或损坏的脚本／数据文件（显示前 4 项）：%@",
                              Int64(health.emptyScriptFiles.count), preview)
                : L10n.format("发现 %lld 个空或损坏的脚本／数据文件：%@",
                              Int64(health.emptyScriptFiles.count), preview)
            add("game-broken-files", .notice, L10n.string("发现空文件或损坏的脚本文件"),
                detail,
                L10n.string("如果游戏出现黑屏、卡死或报错，请重新完整解压游戏包。"))
        }

        if !health.conflictingTranslationPlugins.isEmpty {
            let list = health.conflictingTranslationPlugins.prefix(4).joined(separator: "、")
            add("translation-plugin-conflict", .notice, L10n.string("检测到游戏自带第三方翻译插件"),
                L10n.format("插件目录中存在：%@", list),
                L10n.string("同时启用 Tsumigeya 内置翻译可能造成重复替换或乱码，建议二选一使用。"))
        }
    }

    private static func failureID(_ failure: LaunchFailure) -> String {
        switch failure {
        case .engineBinaryMissing, .notExecutable: return "runtime-binary"
        case .gameFolderMissing: return "game-folder"
        case .unsupportedEngine: return "engine-launchable"
        case .spawnFailed: return "launch-plan"
        }
    }

    private static func failureTitle(_ failure: LaunchFailure) -> String {
        switch failure {
        case .engineBinaryMissing: return L10n.string("找不到引擎运行时")
        case .gameFolderMissing: return L10n.string("游戏目录不存在")
        case .notExecutable: return L10n.string("引擎运行时不可执行")
        case .unsupportedEngine: return L10n.string("引擎不支持启动")
        case .spawnFailed: return L10n.string("启动准备失败")
        }
    }

    private static func failureDetail(_ failure: LaunchFailure) -> String {
        switch failure {
        case .engineBinaryMissing(let binary): return binary
        case .gameFolderMissing(let folder): return folder
        case .notExecutable(let binary): return binary
        case .unsupportedEngine(let engine): return engine
        case .spawnFailed(let message): return message
        }
    }

    private static func failureAction(_ failure: LaunchFailure) -> String {
        switch failure {
        case .engineBinaryMissing: return L10n.string("去「引擎管理」页安装或修复这个引擎。")
        case .gameFolderMissing: return L10n.string("确认游戏没有被移动或删除；如果已经移动，请重新定位。")
        case .notExecutable: return L10n.string("请在「引擎管理」页重装该引擎。")
        case .unsupportedEngine: return L10n.string("这个引擎当前没有可用的 macOS 启动流程。")
        case .spawnFailed: return L10n.string("检查游戏目录权限和运行时配置后重试。")
        }
    }
}
