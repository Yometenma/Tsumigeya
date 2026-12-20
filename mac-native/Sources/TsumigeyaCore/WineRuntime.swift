import Foundation
import CryptoKit
import CoreText

/// Wine 是后备启动方式；只有没有匹配到专用运行时的 Windows 程序才使用它。
public enum WineRuntime {
    public static let defaultLocale = "ja_JP.UTF-8"
    public static let supportedLocales = ["ja_JP.UTF-8", "zh_CN.UTF-8", "en_US.UTF-8"]

    private static let unityAuxiliaryExecutables: Set<String> = [
        "unitycrashhandler64.exe",
        "unitycrashhandler32.exe",
    ]

    public static func canonicalEngine(_ engine: String) -> String {
        ["unity", "rpgbakin", "wolfrpg"].contains(engine) ? "wine" : engine
    }

    public static func backend(dataDir: String) -> ManagedWineBackend {
        ManagedWineBackend(dataDir: dataDir)
    }

    public static func binary(
        _ dataDir: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String {
        ManagedWineBackend.resolveWineBinary(
            in: BinaryPaths.depsDir(dataDir, "wine", "wine"),
            fileExists: fileExists
        )
    }

    public static func server(for binary: String) -> String {
        ManagedWineBackend.server(for: binary)
    }

    public static func prefix(
        dataDir: String,
        folder: String,
        gameID: String = "",
        backendID: String = WineBackendKind.managed.rawValue
    ) -> String {
        let identity = gameID.isEmpty ? URL(fileURLWithPath: folder).standardizedFileURL.resolvingSymlinksInPath().path : "game:" + gameID
        let digest = CryptoKit.SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        // 环境和存档不能放在 modules 内，否则卸载运行时会删掉用户数据；非内置后端独立前缀防止版本混写损坏容器。
        let base = dataDir + "/wine-prefixes/" + digest
        if backendID.isEmpty || backendID == WineBackendKind.managed.rawValue {
            return base
        }
        return base + "-" + backendID
    }

    public static func lastLaunchLogPath(
        dataDir: String,
        folder: String,
        gameID: String = "",
        backendID: String = WineBackendKind.managed.rawValue
    ) -> String {
        prefix(dataDir: dataDir, folder: folder, gameID: gameID, backendID: backendID) + ".last-launch.log"
    }

    public static func phasePath(for prefix: String) -> String {
        prefix + ".phase"
    }

    public static func phase(
        dataDir: String,
        folder: String,
        gameID: String = "",
        backendID: String = WineBackendKind.managed.rawValue
    ) -> WineLaunchPhase? {
        let path = phasePath(for: prefix(dataDir: dataDir, folder: folder, gameID: gameID, backendID: backendID))
        guard let raw = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return WineLaunchPhase(rawValue: raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public static var supervisor: String {
        Bundle.module.url(forResource: "supervisor", withExtension: "sh", subdirectory: "Wine")!.path
    }

    /// 不把仅仅改了扩展名的文件当作 Windows 可执行程序。
    public static func isExecutable(_ path: String) -> Bool {
        guard DetectPath.pathExtLower(path) == "exe",
              let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 64), header.count == 64,
              header[0] == 0x4d, header[1] == 0x5a else { return false }
        let offset = header[60..<64].enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << ($1.offset * 8) }
        guard offset >= 64, (try? handle.seek(toOffset: offset)) != nil,
              let signature = try? handle.read(upToCount: 4) else { return false }
        return signature == Data([0x50, 0x45, 0, 0])
    }

    public static func executables(in folder: String) -> [String] {
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return entries.sorted().map { (folder as NSString).appendingPathComponent($0) }.filter(isExecutable)
    }

    public static func isUnityFolder(
        _ folder: String,
        listDir: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
    ) -> Bool {
        let entries = listDir(folder)
        let hasPlayer = entries.contains { $0.lowercased() == "unityplayer.dll" }
        let hasDataDir = entries.contains {
            let lower = $0.lowercased()
            return lower.hasSuffix("_data") && lower.count > 5
        }
        return hasPlayer && hasDataDir
    }

    public static func hasUnityD3D12(
        _ folder: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        listDir: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
    ) -> Bool {
        guard isUnityFolder(folder, listDir: listDir) else { return false }
        if fileExists((folder as NSString).appendingPathComponent("D3D12/D3D12Core.dll"))
            || fileExists((folder as NSString).appendingPathComponent("d3d12/D3D12Core.dll")) {
            return true
        }
        let d3d12Dir = (folder as NSString).appendingPathComponent("D3D12")
        return listDir(d3d12Dir).contains { $0.lowercased() == "d3d12core.dll" }
    }

    public static func hasD3D12Indicators(
        _ folder: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        listDir: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
    ) -> Bool {
        if hasUnityD3D12(folder, fileExists: fileExists, listDir: listDir) {
            return true
        }
        let directPaths = [
            "D3D12/D3D12Core.dll",
            "d3d12/D3D12Core.dll",
            "D3D12Core.dll",
            "d3d12core.dll",
        ]
        for relative in directPaths {
            if fileExists((folder as NSString).appendingPathComponent(relative)) {
                return true
            }
        }
        if listDir(folder).contains(where: { $0.lowercased() == "d3d12core.dll" }) {
            return true
        }
        for sub in ["D3D12", "d3d12"] {
            let dir = (folder as NSString).appendingPathComponent(sub)
            if listDir(dir).contains(where: { $0.lowercased() == "d3d12core.dll" }) {
                return true
            }
        }
        return false
    }

    /// 列出目录中的主程序候选；识别到 Unity 目录时排除内置崩溃上报程序。
    public static func primaryExecutables(
        in folder: String,
        listDir: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
    ) -> [String] {
        let isUnity = isUnityFolder(folder, listDir: listDir)
        return listDir(folder).sorted()
            .filter { !(isUnity && unityAuxiliaryExecutables.contains($0.lowercased())) }
            .map { (folder as NSString).appendingPathComponent($0) }
            .filter(isExecutable)
    }

    public static func resolveEntry(folder: String, selected: String?, override: String? = nil,
                                    fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
                                    listDir: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }) -> Result<String, LaunchFailure> {
        if let override, !override.isEmpty {
            let entry = (override as NSString).isAbsolutePath ? override : (folder as NSString).appendingPathComponent(override)
            guard fileExists(entry), isExecutable(entry) else {
                return .failure(.spawnFailed(message: L10n.string("指定的 Windows 启动文件不存在或不是有效的 EXE，请在游戏设置中重新选择。")))
            }
            return .success(entry)
        }
        if let selected, fileExists(selected), isExecutable(selected) { return .success(selected) }
        let candidates = primaryExecutables(in: folder, listDir: listDir)
        guard candidates.count == 1, let entry = candidates.first else {
            return .failure(.spawnFailed(message: candidates.isEmpty
                ? L10n.string("游戏目录中没有有效的 Windows EXE，请选择游戏的启动文件。")
                : L10n.string("游戏目录有多个 EXE，请在游戏设置的“Windows 启动文件”中选择正确入口，不会自动运行安装或卸载程序。")))
        }
        return .success(entry)
    }

    public static func parseOptions(from gameArgs: [String: JSONValue]) -> Result<WineLaunchOptions, LaunchFailure> {
        let backendRaw = gameArgs["wineBackend"]?.stringValue ?? WineBackendSelection.default.rawValue
        guard let backendSelection = WineBackendSelection(rawValue: backendRaw) else {
            return .failure(.spawnFailed(message: L10n.string("请选择受支持的 Wine 后端。")))
        }
        let locale = gameArgs["locale"]?.stringValue ?? defaultLocale
        guard supportedLocales.contains(locale) else {
            return .failure(.spawnFailed(message: L10n.string("请选择受支持的 Windows 语言环境。")))
        }
        let graphicsRaw = gameArgs["graphicsBackend"]?.stringValue ?? WineGraphicsBackend.auto.rawValue
        guard let graphics = WineGraphicsBackend(rawValue: graphicsRaw) else {
            return .failure(.spawnFailed(message: L10n.string("请选择受支持的图形后端。")))
        }
        let syncRaw = gameArgs["syncMode"]?.stringValue ?? WineSyncMode.msync.rawValue
        guard let sync = WineSyncMode(rawValue: syncRaw) else {
            return .failure(.spawnFailed(message: L10n.string("请选择受支持的线程同步模式。")))
        }
        let forceD3D11: WineForceD3D11
        if let rawValue = gameArgs["forceD3D11"] {
            if let str = rawValue.stringValue, let parsed = WineForceD3D11(rawValue: str) {
                forceD3D11 = parsed
            } else if let flag = rawValue.boolValue {
                forceD3D11 = flag ? .on : .off
            } else {
                return .failure(.spawnFailed(message: L10n.string("请选择受支持的 Direct3D 11 兼容模式。")))
            }
        } else {
            forceD3D11 = .auto
        }
        let debugLog = gameArgs["debugLog"]?.boolValue ?? false
        let retinaMode = gameArgs["retinaMode"]?.boolValue ?? false

        let desktopRaw = gameArgs["virtualDesktop"]?.stringValue ?? WineVirtualDesktop.off.rawValue
        guard let virtualDesktop = WineVirtualDesktop(rawValue: desktopRaw) else {
            return .failure(.spawnFailed(message: L10n.string("请选择受支持的虚拟桌面分辨率。")))
        }

        let winVerRaw = gameArgs["windowsVersion"]?.stringValue ?? WineWindowsVersion.win10.rawValue
        guard let windowsVersion = WineWindowsVersion(rawValue: winVerRaw) else {
            return .failure(.spawnFailed(message: L10n.string("请选择受支持的 Windows 版本。")))
        }

        let bepInExCompat = gameArgs["bepInExCompat"]?.boolValue ?? false

        var dllOverrides: [String] = []
        if let rawOverrides = gameArgs["dllOverrides"] {
            guard let array = rawOverrides.arrayValue, array.allSatisfy({ $0.stringValue != nil }) else {
                return .failure(.spawnFailed(message: L10n.string("自定义 DLL 覆盖必须是字符串列表，每行一项（如 winhttp=n,b）。")))
            }
            for item in array.compactMap(\.stringValue) {
                let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let parts = trimmed.split(separator: ";").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                for part in parts {
                    guard let eq = part.firstIndex(of: "=") else {
                        return .failure(.spawnFailed(message: String(format: L10n.string("无效的 DLL 覆盖项「%@」，请使用「模块名=模式」格式（如 winhttp=n,b）。"), part)))
                    }
                    let dll = part[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
                    let mode = part[part.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !dll.isEmpty, !mode.isEmpty else {
                        return .failure(.spawnFailed(message: String(format: L10n.string("无效的 DLL 覆盖项「%@」，请使用「模块名=模式」格式（如 winhttp=n,b）。"), part)))
                    }
                }
                dllOverrides.append(trimmed)
            }
        }

        var customEnvironment: [String: String] = [:]
        if let rawEnv = gameArgs["customEnvironment"] {
            guard let array = rawEnv.arrayValue, array.allSatisfy({ $0.stringValue != nil }) else {
                return .failure(.spawnFailed(message: L10n.string("自定义环境变量必须是字符串列表，每行一项（KEY=VALUE）。")))
            }
            for item in array.compactMap(\.stringValue) {
                let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                guard let eq = trimmed.firstIndex(of: "=") else {
                    return .failure(.spawnFailed(message: String(format: L10n.string("无效的环境变量「%@」，请使用 KEY=VALUE 格式。"), trimmed)))
                }
                let key = trimmed[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
                let val = String(trimmed[trimmed.index(after: eq)...])
                guard !key.isEmpty, key.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
                    return .failure(.spawnFailed(message: String(format: L10n.string("无效的环境变量「%@」，请使用 KEY=VALUE 格式。"), trimmed)))
                }
                customEnvironment[key] = val
            }
        }

        return .success(WineLaunchOptions(
            backendSelection: backendSelection,
            graphicsBackend: graphics,
            syncMode: sync,
            forceD3D11: forceD3D11,
            locale: locale,
            debugLog: debugLog,
            retinaMode: retinaMode,
            virtualDesktop: virtualDesktop,
            windowsVersion: windowsVersion,
            bepInExCompat: bepInExCompat,
            dllOverrides: dllOverrides,
            customEnvironment: customEnvironment
        ))
    }

    public static func plan(
        _ ctx: LaunchContext,
        backend: (any WineBackend)? = nil,
        fileExists: (String) -> Bool,
        listDir: (String) -> [String],
        performPreparation: Bool = false
    ) -> Result<LaunchPlan, LaunchFailure> {
        let options: WineLaunchOptions
        switch parseOptions(from: ctx.gameArgs) {
        case .failure(let error): return .failure(error)
        case .success(let parsed): options = parsed
        }

        let resolvedBackend: any WineBackend = backend ?? WineBackendResolver.resolve(
            dataDir: ctx.dataDir,
            configuration: ctx.wineBackendConfiguration,
            gameSelection: options.backendSelection,
            fileExists: fileExists
        )
        let binary: String
        if let managed = resolvedBackend as? ManagedWineBackend {
            binary = managed.resolveWineBinary(
                for: options,
                prepareDXMT: performPreparation,
                fileExists: fileExists
            )
        } else if let crossover = resolvedBackend as? CrossOverWineBackend {
            binary = crossover.resolveWineBinary(fileExists: fileExists)
        } else if let custom = resolvedBackend as? CustomWineBackend {
            binary = CustomWineBackend.resolveWineBinary(from: custom.configuredPath, fileExists: fileExists)
        } else {
            binary = resolvedBackend.wineBinaryPath
        }

        if binary.isEmpty || !fileExists(binary) || !fileExists(server(for: binary)) {
            switch resolvedBackend.kind {
            case .managed:
                return .failure(.engineBinaryMissing(binary: binary))
            case .crossover:
                return .failure(.spawnFailed(message: L10n.string("未在本机检测到 CrossOver，请确认已安装 CrossOver.app 或切回内置 Wine 后端。")))
            case .custom:
                if let custom = resolvedBackend as? CustomWineBackend, custom.configuredPath.isEmpty {
                    return .failure(.spawnFailed(message: L10n.string("尚未配置自定义 Wine 路径，请在「设置 → 通用 → 启动与引擎」中指定有效的 Wine 目录。")))
                }
                return .failure(.spawnFailed(message: String(
                    format: L10n.string("自定义外部 Wine 不可用（缺少 wine 或 wineserver）：%@"),
                    binary.isEmpty ? L10n.string("未配置路径") : binary
                )))
            }
        }

        let entry: String
        switch resolveEntry(folder: ctx.folder, selected: ctx.gamePath,
                            override: ctx.gameArgs["executable"]?.stringValue,
                            fileExists: fileExists, listDir: listDir) {
        case .failure(let error): return .failure(error)
        case .success(let path): entry = path
        }

        var arguments: [String]
        if let value = ctx.gameArgs["arguments"] {
            guard let array = value.arrayValue, array.allSatisfy({ $0.stringValue != nil }) else {
                return .failure(.spawnFailed(message: L10n.string("Wine 启动参数必须是字符串列表，每一项单独填写。")))
            }
            arguments = array.compactMap(\.stringValue)
        } else { arguments = [] }

        let entryDir = (entry as NSString).deletingLastPathComponent
        let shouldForceD3D11: Bool
        switch options.forceD3D11 {
        case .on:
            shouldForceD3D11 = true
        case .off:
            shouldForceD3D11 = false
        case .auto:
            shouldForceD3D11 = resolvedBackend.kind != .crossover
                && hasUnityD3D12(entryDir, fileExists: fileExists, listDir: listDir)
        }
        if shouldForceD3D11 && !arguments.contains(where: { $0.lowercased().hasPrefix("-force-") }) {
            arguments.append("-force-d3d11")
        }

        let prefix = prefix(dataDir: ctx.dataDir, folder: ctx.folder, gameID: ctx.gameID, backendID: resolvedBackend.id)
        let environment = resolvedBackend.environment(prefix: prefix, options: options, fileExists: fileExists)
        return .success(LaunchPlan(binary: binary, args: [entry] + arguments,
                                   cwd: entryDir, engine: "wine",
                                   environment: environment,
                                   wineOptions: options))
    }

    public static func configRegistryPath(for prefix: String) -> String {
        prefix + ".config.reg"
    }

    public static func configRegistryAppliedPath(for prefix: String) -> String {
        prefix + ".config.reg.applied"
    }

    /// 仅覆盖受管的少数注册表键（Retina / 虚拟桌面 / Windows 版本），不触碰用户在 winecfg 中修改的其他项。
    public static func configRegistryContent(for options: WineLaunchOptions) -> String {
        var lines: [String] = [
            "Windows Registry Editor Version 5.00",
            "",
            "[HKEY_CURRENT_USER\\Software\\Wine]",
            "\"Version\"=\"\(options.windowsVersion.rawValue)\"",
            "",
            "[HKEY_CURRENT_USER\\Software\\Wine\\Mac Driver]",
            "\"RetinaMode\"=\"\(options.retinaMode ? "Y" : "N")\"",
            "",
            "[HKEY_CURRENT_USER\\Software\\Wine\\Explorer]",
        ]
        if let resolution = options.virtualDesktop.resolution {
            lines.append("\"Desktop\"=\"Default\"")
            lines.append("")
            lines.append("[HKEY_CURRENT_USER\\Software\\Wine\\Explorer\\Desktops]")
            lines.append("\"Default\"=\"\(resolution)\"")
        } else {
            lines.append("\"Desktop\"=-")
        }

        // 与 Windows 语言环境联动写入代码页，减少老日/中文同人游戏 ANSI 乱码与启动异常。
        let codePage: (acp: String, oemcp: String, maccp: String)
        if options.locale.lowercased().hasPrefix("ja") {
            codePage = ("932", "932", "10001")
        } else if options.locale.lowercased().hasPrefix("zh") {
            codePage = ("936", "936", "10008")
        } else {
            codePage = ("1252", "437", "10000")
        }
        lines.append("")
        lines.append("[HKEY_LOCAL_MACHINE\\System\\CurrentControlSet\\Control\\Nls\\CodePage]")
        lines.append("\"ACP\"=\"\(codePage.acp)\"")
        lines.append("\"OEMCP\"=\"\(codePage.oemcp)\"")
        lines.append("\"MACCP\"=\"\(codePage.maccp)\"")
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// 幂等写出待应用配置注册表：若容器已初始化且上次已应用内容完全一致则跳过，避免无谓拉起 regedit。
    @discardableResult
    public static func prepareConfigRegistry(
        prefix: String,
        options: WineLaunchOptions,
        force: Bool = false,
        fileManager: FileManager = .default
    ) throws -> Bool {
        let content = configRegistryContent(for: options)
        guard let encoded = content.data(using: .utf16) else { return false }
        let pendingPath = configRegistryPath(for: prefix)
        let appliedPath = configRegistryAppliedPath(for: prefix)

        if !force,
           fileManager.fileExists(atPath: prefix + "/system.reg"),
           let applied = fileManager.contents(atPath: appliedPath),
           applied == encoded {
            if fileManager.fileExists(atPath: pendingPath) {
                try? fileManager.removeItem(atPath: pendingPath)
            }
            return false
        }

        try encoded.write(to: URL(fileURLWithPath: pendingPath), options: .atomic)
        return true
    }

    /// 默认仅新建环境使用；`force: true` 时可对已有容器安全重修字体映射，不触碰存档与其他配置。
    public static func prepareFonts(
        prefix: String,
        force: Bool = false,
        availableFamilies: [String]? = nil,
        fileManager: FileManager = .default
    ) throws {
        if !force && fileManager.fileExists(atPath: prefix + "/system.reg") { return }
        #if os(macOS)
        let families = availableFamilies ?? ((CTFontManagerCopyAvailableFontFamilyNames() as? [String]) ?? [])
        #else
        let families = availableFamilies ?? []
        #endif
        let chineseFamily = ["STHeiti", "Heiti SC", "Hiragino Sans GB"].first(where: families.contains)
        let japaneseGothic = ["Hiragino Kaku Gothic ProN", "Hiragino Sans", "Hiragino Kaku Gothic Pro", "Osaka"].first(where: families.contains)
        let japaneseMincho = ["Hiragino Mincho ProN", "Hiragino Mincho Pro"].first(where: families.contains) ?? japaneseGothic

        var pairs: [(String, String)] = []
        if let chineseFamily {
            for name in [
                "SimSun", "NSimSun", "SimHei", "Microsoft YaHei", "Microsoft YaHei UI",
                "宋体", "新宋体", "黑体", "微软雅黑",
                "Tahoma", "MS Sans Serif", "System", "MS Shell Dlg", "MS Shell Dlg 2",
            ] {
                pairs.append((name, chineseFamily))
            }
        }
        if let japaneseGothic {
            for name in [
                "MS Gothic", "MS PGothic", "MS UI Gothic", "Meiryo", "Meiryo UI", "Yu Gothic", "Yu Gothic UI",
                "ＭＳ ゴシック", "ＭＳ Ｐゴシック", "MSゴシック", "MSPゴシック", "メイリオ", "游ゴシック", "游ゴシック体",
            ] {
                pairs.append((name, japaneseGothic))
            }
        }
        if let japaneseMincho {
            for name in [
                "MS Mincho", "MS PMincho", "Yu Mincho",
                "ＭＳ 明朝", "ＭＳ Ｐ明朝", "MS明朝", "MSP明朝", "游明朝", "游明朝体",
            ] {
                pairs.append((name, japaneseMincho))
            }
        }
        guard !pairs.isEmpty else { return }

        let values = pairs.map { "\"\($0.0)\"=\"\($0.1)\"" }.joined(separator: "\r\n")
        let registry = "Windows Registry Editor Version 5.00\r\n\r\n[HKEY_LOCAL_MACHINE\\Software\\Microsoft\\Windows NT\\CurrentVersion\\FontSubstitutes]\r\n" + values + "\r\n"
        try registry.write(toFile: prefix + ".fonts.reg", atomically: true, encoding: .utf16)
    }

    /// 对已有容器安全重修中日文字体映射，下次启动时仅更新 `FontSubstitutes`。
    public static func repairFonts(
        prefix: String,
        availableFamilies: [String]? = nil,
        fileManager: FileManager = .default
    ) throws {
        try prepareFonts(prefix: prefix, force: true, availableFamilies: availableFamilies, fileManager: fileManager)
    }

    public static func lastExit(
        dataDir: String,
        folder: String,
        gameID: String = "",
        backendID: String = WineBackendKind.managed.rawValue
    ) -> Int? {
        let path = prefix(dataDir: dataDir, folder: folder, gameID: gameID, backendID: backendID) + ".exit"
        guard let value = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return Int(value.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public static func rosettaAvailable() -> Bool {
        #if os(macOS)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/arch")
        process.arguments = ["-x86_64", "/usr/bin/true"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run(); process.waitUntilExit(); return process.terminationStatus == 0 }
        catch { return false }
        #else
        return false
        #endif
    }

    public static func prepareHost(arch: String, acceptRosettaLicense: Bool) throws {
        #if os(macOS)
        guard arch == "arm64", !rosettaAvailable() else { return }
        guard acceptRosettaLicense else {
            throw InstallError.invalidManifest(module: "Wine", reason: L10n.string("需要 Rosetta 2。请在应用中确认 Apple 许可后安装，或为命令行安装添加 --accept-rosetta-license。"))
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/softwareupdate")
        process.arguments = ["--install-rosetta", "--agree-to-license"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0, rosettaAvailable() else {
            throw InstallError.invalidManifest(module: "Wine", reason: L10n.string("Rosetta 2 安装未完成，请检查网络或系统权限后重试。"))
        }
        #else
        throw InstallError.invalidManifest(module: "Wine", reason: L10n.string("当前平台不支持 Wine 运行时。"))
        #endif
    }

    public static let argumentSchema: [String: JSONValue] = [
        "wineBackend": .object([
            "type": .string("dropdown"),
            "label": .string(L10n.string("Wine 后端")),
            "default": .string(WineBackendSelection.default.rawValue),
            "options": .array(WineBackendSelection.allCases.map { .string($0.rawValue) }),
        ]),
        "executable": .object(["type": .string("text"), "label": .string(L10n.string("Windows 启动文件")), "default": .string("")]),
        "arguments": .object(["type": .string("array"), "label": .string(L10n.string("启动参数（每行一项）")), "default": .array([])]),
        "locale": .object([
            "type": .string("dropdown"),
            "label": .string(L10n.string("Windows 语言环境")),
            "default": .string(defaultLocale),
            "options": .array(supportedLocales.map(JSONValue.string)),
        ]),
        "graphicsBackend": .object([
            "type": .string("dropdown"),
            "label": .string(L10n.string("图形渲染后端")),
            "default": .string(WineGraphicsBackend.auto.rawValue),
            "options": .array(WineGraphicsBackend.allCases.map { .string($0.rawValue) }),
        ]),
        "retinaMode": .object([
            "type": .string("boolean"),
            "label": .string(L10n.string("Retina 高分屏模式")),
            "default": .bool(false),
        ]),
        "virtualDesktop": .object([
            "type": .string("dropdown"),
            "label": .string(L10n.string("虚拟桌面模式")),
            "default": .string(WineVirtualDesktop.off.rawValue),
            "options": .array(WineVirtualDesktop.allCases.map { .string($0.rawValue) }),
        ]),
        "windowsVersion": .object([
            "type": .string("dropdown"),
            "label": .string(L10n.string("Windows 版本")),
            "default": .string(WineWindowsVersion.win10.rawValue),
            "options": .array(WineWindowsVersion.allCases.map { .string($0.rawValue) }),
        ]),
        "bepInExCompat": .object([
            "type": .string("boolean"),
            "label": .string(L10n.string("BepInEx / XUnity 汉化兼容")),
            "default": .bool(false),
        ]),
        "syncMode": .object([
            "type": .string("dropdown"),
            "label": .string(L10n.string("线程同步模式")),
            "default": .string(WineSyncMode.msync.rawValue),
            "options": .array(WineSyncMode.allCases.map { .string($0.rawValue) }),
        ]),
        "forceD3D11": .object([
            "type": .string("dropdown"),
            "label": .string(L10n.string("强制 Direct3D 11")),
            "default": .string(WineForceD3D11.auto.rawValue),
            "options": .array(WineForceD3D11.allCases.map { .string($0.rawValue) }),
        ]),
        "dllOverrides": .object([
            "type": .string("array"),
            "label": .string(L10n.string("自定义 DLL 覆盖（每行一项）")),
            "default": .array([]),
        ]),
        "customEnvironment": .object([
            "type": .string("array"),
            "label": .string(L10n.string("自定义环境变量（每行 KEY=VALUE）")),
            "default": .array([]),
        ]),
        "debugLog": .object([
            "type": .string("boolean"),
            "label": .string(L10n.string("详细调试日志")),
            "default": .bool(false),
        ]),
    ]
}
