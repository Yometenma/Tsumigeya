import Foundation
import Synchronization

public enum WineRuntimePackageID: String, CaseIterable, Codable, Sendable, Equatable, Identifiable {
    case vcredist
    case dx9
    case lavfilters

    public var id: String { rawValue }
}

public struct WineRuntimeAsset: Sendable, Equatable {
    public let filename: String
    public let url: String
    public let sha256: String
    public let installArgs: [String]
    public let acceptedExitCodes: Set<Int32>
    public let requiresDirectXExtract: Bool

    public init(
        filename: String,
        url: String,
        sha256: String,
        installArgs: [String],
        acceptedExitCodes: Set<Int32> = [0],
        requiresDirectXExtract: Bool = false
    ) {
        self.filename = filename
        self.url = url
        self.sha256 = sha256
        self.installArgs = installArgs
        self.acceptedExitCodes = acceptedExitCodes
        self.requiresDirectXExtract = requiresDirectXExtract
    }
}

public struct WineRuntimePackage: Sendable, Equatable, Identifiable {
    public let id: WineRuntimePackageID
    public let version: String
    public let assets: [WineRuntimeAsset]

    public init(id: WineRuntimePackageID, version: String, assets: [WineRuntimeAsset]) {
        self.id = id
        self.version = version
        self.assets = assets
    }

    public var displayName: String {
        switch id {
        case .vcredist:
            return L10n.string("VC++ 2015–2022 运行库 (x64 + x86)")
        case .dx9:
            return L10n.string("DirectX 9 常用组件")
        case .lavfilters:
            return L10n.string("LAVFilters 音视频解码器")
        }
    }

    public var summary: String {
        switch id {
        case .vcredist:
            return L10n.string("修复缺少 vcruntime140 / msvcp140 等常见 C++ 运行库报错。")
        case .dx9:
            return L10n.string("补齐 d3dx9、xinput、xact 等老旧 3D / 2D 同人游戏常用 DirectX 组件。")
        case .lavfilters:
            return L10n.string("修复同人 Galgame 与 RPG 过场 OP / WMV / MP4 播片黑屏、卡死或无声问题。")
        }
    }
}

public enum WineRuntimeInstallStage: Sendable, Equatable {
    case downloading(receivedBytes: Int64, totalBytes: Int64?)
    case verifying
    case extracting
    case installing
    case completed
}

public struct WineRuntimeInstallProgress: Sendable, Equatable {
    public let packageID: WineRuntimePackageID
    public let stepIndex: Int
    public let stepCount: Int
    public let assetName: String
    public let stage: WineRuntimeInstallStage

    public init(
        packageID: WineRuntimePackageID,
        stepIndex: Int,
        stepCount: Int,
        assetName: String,
        stage: WineRuntimeInstallStage
    ) {
        self.packageID = packageID
        self.stepIndex = stepIndex
        self.stepCount = stepCount
        self.assetName = assetName
        self.stage = stage
    }
}

public enum WineRuntimeInstallError: Error, Sendable, Equatable, LocalizedError {
    case engineMissing(binary: String)
    case checksumMismatch(file: String, expected: String, actual: String)
    case downloadFailed(String)
    case executionFailed(step: String, exitCode: Int32)
    case cancelled
    case ioFailed(String)

    public var errorDescription: String? { message }

    public var message: String {
        switch self {
        case .engineMissing:
            return L10n.string("未安装 Wine 运行时，请先在「引擎管理」页安装 Wine。")
        case .checksumMismatch(let file, _, _):
            return String(format: L10n.string("运行库校验失败（SHA-256 不匹配）：%@，请重试下载。"), file)
        case .downloadFailed(let detail):
            return detail
        case .executionFailed(let step, let code):
            return String(format: L10n.string("运行库安装失败（%@，退出码 %lld），请查看最近启动日志排查。"), step, Int64(code))
        case .cancelled:
            return L10n.string("已取消运行库补齐。")
        case .ioFailed(let reason):
            return String(format: L10n.string("准备运行库安装环境失败：%@"), reason)
        }
    }
}

public struct InstalledWineRuntimeRecord: Codable, Sendable, Equatable {
    public let id: WineRuntimePackageID
    public let version: String
    public let installedAt: Date

    public init(id: WineRuntimePackageID, version: String, installedAt: Date = Date()) {
        self.id = id
        self.version = version
        self.installedAt = installedAt
    }
}

public struct WineSupervisorCommand: Sendable, Equatable {
    public let binary: String
    public let arguments: [String]
    public let cwd: String
    public let environment: [String: String]

    public init(binary: String, arguments: [String], cwd: String, environment: [String: String]) {
        self.binary = binary
        self.arguments = arguments
        self.cwd = cwd
        self.environment = environment
    }
}

public enum WineRuntimePackages {
    public typealias CommandRunner = @Sendable (WineSupervisorCommand) async throws -> Int32

    public static let catalog: [WineRuntimePackage] = [
        WineRuntimePackage(
            id: .vcredist,
            version: "14.44-2015-2022",
            assets: [
                WineRuntimeAsset(
                    filename: "VC_redist.x64.exe",
                    url: "https://download.visualstudio.microsoft.com/download/pr/e9604e21-4b79-4096-a4b3-1b63d4b55b4d/CC0FF0EB1DC3F5188AE6300FAEF32BF5BEEBA4BDD6E8E445A9184072096B713B/VC_redist.x64.exe",
                    sha256: "cc0ff0eb1dc3f5188ae6300faef32bf5beeba4bdd6e8e445a9184072096b713b",
                    installArgs: ["/install", "/quiet", "/norestart"],
                    // Windows 1638/3010 在 POSIX waitpid 下会被截断为低 8 位（102/194）。
                    acceptedExitCodes: [0, 102, 194, 1638, 3010]
                ),
                WineRuntimeAsset(
                    filename: "VC_redist.x86.exe",
                    url: "https://download.visualstudio.microsoft.com/download/pr/e9604e21-4b79-4096-a4b3-1b63d4b55b4d/0C09F2611660441084CE0DF425C51C11E147E6447963C3690F97E0B25C55ED64/VC_redist.x86.exe",
                    sha256: "0c09f2611660441084ce0df425c51c11e147e6447963c3690f97e0b25c55ed64",
                    installArgs: ["/install", "/quiet", "/norestart"],
                    acceptedExitCodes: [0, 102, 194, 1638, 3010]
                ),
            ]
        ),
        WineRuntimePackage(
            id: .dx9,
            version: "2010.06",
            assets: [
                WineRuntimeAsset(
                    filename: "directx_Jun2010_redist.exe",
                    url: "https://download.microsoft.com/download/8/4/A/84A35BF1-DAFE-4AE8-82AF-AD2AE20B6B14/directx_Jun2010_redist.exe",
                    sha256: "053f76dcbb28802e23341b6a787e3b0791c0fa5c8d4d011b1044172dbf89c73b",
                    installArgs: ["/silent"],
                    acceptedExitCodes: [0],
                    requiresDirectXExtract: true
                ),
            ]
        ),
        WineRuntimePackage(
            id: .lavfilters,
            version: "0.79.2",
            assets: [
                WineRuntimeAsset(
                    filename: "LAVFilters-0.79.2-Installer.exe",
                    url: "https://github.com/Nevcairiel/LAVFilters/releases/download/0.79.2/LAVFilters-0.79.2-Installer.exe",
                    sha256: "",
                    installArgs: ["/VERYSILENT", "/NORESTART"],
                    acceptedExitCodes: [0]
                ),
            ]
        ),
    ]

    public static func package(for id: WineRuntimePackageID) -> WineRuntimePackage {
        catalog.first { $0.id == id }!
    }

    public static func cacheDir(dataDir: String) -> String {
        URL(fileURLWithPath: dataDir)
            .appendingPathComponent("cache")
            .appendingPathComponent("wine-runtimes")
            .path
    }

    public static func statePath(for prefix: String) -> String {
        prefix + ".runtimes.json"
    }

    public static func installedRecords(
        prefix: String,
        fileManager: FileManager = .default
    ) -> [WineRuntimePackageID: InstalledWineRuntimeRecord] {
        let path = statePath(for: prefix)
        guard let data = fileManager.contents(atPath: path),
              let records = try? JSONDecoder().decode([InstalledWineRuntimeRecord].self, from: data) else {
            return [:]
        }
        return Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
    }

    public static func markInstalled(
        _ package: WineRuntimePackage,
        prefix: String,
        installedAt: Date = Date(),
        fileManager: FileManager = .default
    ) throws {
        var existing = installedRecords(prefix: prefix, fileManager: fileManager)
        existing[package.id] = InstalledWineRuntimeRecord(
            id: package.id,
            version: package.version,
            installedAt: installedAt
        )
        let ordered = WineRuntimePackageID.allCases.compactMap { existing[$0] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(ordered)
        let url = URL(fileURLWithPath: statePath(for: prefix))
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// 命中缓存且 SHA-256 一致则直接复用，否则下载到临时文件、校验后再原子落盘。
    public static func ensureCached(
        asset: WineRuntimeAsset,
        cacheDir: String,
        transport: any DownloadTransport = URLSessionTransport(),
        fileManager: FileManager = .default,
        onStage: @Sendable (WineRuntimeInstallStage) -> Void = { _ in }
    ) async throws -> String {
        let dirURL = URL(fileURLWithPath: cacheDir)
        do {
            try fileManager.createDirectory(at: dirURL, withIntermediateDirectories: true)
        } catch {
            throw WineRuntimeInstallError.ioFailed(error.localizedDescription)
        }

        let targetURL = dirURL.appendingPathComponent(asset.filename)
        if fileManager.fileExists(atPath: targetURL.path) {
            onStage(.verifying)
            if asset.sha256.isEmpty {
                let size = (try? fileManager.attributesOfItem(atPath: targetURL.path)[.size] as? NSNumber)?.int64Value ?? 0
                if size > 0 { return targetURL.path }
            } else if let existingHash = SHA256.hexOfFile(at: targetURL.path),
                      existingHash.caseInsensitiveCompare(asset.sha256) == .orderedSame {
                return targetURL.path
            }
            try? fileManager.removeItem(at: targetURL)
        }

        if Task.isCancelled { throw WineRuntimeInstallError.cancelled }

        let tempURL = dirURL.appendingPathComponent(".\(asset.filename).\(UUID().uuidString).tmp")
        defer { try? fileManager.removeItem(at: tempURL) }

        let downloader = Downloader(transport: transport)
        do {
            _ = try await downloader.download(asset.url, to: tempURL.path) { progress in
                onStage(.downloading(receivedBytes: progress.receivedBytes, totalBytes: progress.totalBytes))
            }
        } catch DownloadError.cancelled {
            throw WineRuntimeInstallError.cancelled
        } catch is CancellationError {
            throw WineRuntimeInstallError.cancelled
        } catch let error as DownloadError {
            throw WineRuntimeInstallError.downloadFailed(error.message)
        } catch {
            throw WineRuntimeInstallError.downloadFailed(error.localizedDescription)
        }

        if Task.isCancelled { throw WineRuntimeInstallError.cancelled }

        onStage(.verifying)
        if !asset.sha256.isEmpty {
            guard let actual = SHA256.hexOfFile(at: tempURL.path) else {
                throw WineRuntimeInstallError.ioFailed(asset.filename)
            }
            guard actual.caseInsensitiveCompare(asset.sha256) == .orderedSame else {
                throw WineRuntimeInstallError.checksumMismatch(
                    file: asset.filename,
                    expected: asset.sha256,
                    actual: actual
                )
            }
        }

        do {
            if fileManager.fileExists(atPath: targetURL.path) {
                try fileManager.removeItem(at: targetURL)
            }
            try fileManager.moveItem(at: tempURL, to: targetURL)
        } catch {
            throw WineRuntimeInstallError.ioFailed(error.localizedDescription)
        }

        return targetURL.path
    }

    public static func install(
        packageID: WineRuntimePackageID,
        dataDir: String,
        folder: String,
        gameID: String,
        gameArgs: [String: JSONValue] = [:],
        backend: (any WineBackend)? = nil,
        transport: any DownloadTransport = URLSessionTransport(),
        runner: CommandRunner? = nil,
        fileManager: FileManager = .default,
        onProgress: @Sendable (WineRuntimeInstallProgress) -> Void = { _ in }
    ) async throws {
        let pkg = package(for: packageID)
        try await install(
            package: pkg,
            dataDir: dataDir,
            folder: folder,
            gameID: gameID,
            gameArgs: gameArgs,
            backend: backend,
            transport: transport,
            runner: runner,
            fileManager: fileManager,
            onProgress: onProgress
        )
    }

    public static func install(
        package pkg: WineRuntimePackage,
        dataDir: String,
        folder: String,
        gameID: String,
        gameArgs: [String: JSONValue] = [:],
        backend: (any WineBackend)? = nil,
        transport: any DownloadTransport = URLSessionTransport(),
        runner: CommandRunner? = nil,
        fileManager: FileManager = .default,
        onProgress: @Sendable (WineRuntimeInstallProgress) -> Void = { _ in }
    ) async throws {
        let resolvedBackend: any WineBackend = backend ?? WineRuntime.backend(dataDir: dataDir)
        let fileExists: (String) -> Bool = { fileManager.fileExists(atPath: $0) }
        let binary: String
        if let managed = resolvedBackend as? ManagedWineBackend {
            binary = ManagedWineBackend.resolveWineBinary(in: managed.wineDepDir, fileExists: fileExists)
        } else if let custom = resolvedBackend as? CustomWineBackend {
            binary = CustomWineBackend.resolveWineBinary(from: custom.configuredPath, fileExists: fileExists)
        } else {
            binary = resolvedBackend.wineBinaryPath
        }
        guard !binary.isEmpty, fileExists(binary), fileExists(WineRuntime.server(for: binary)) else {
            throw WineRuntimeInstallError.engineMissing(binary: binary)
        }

        let prefix = WineRuntime.prefix(
            dataDir: dataDir,
            folder: folder,
            gameID: gameID,
            backendID: resolvedBackend.id
        )
        let options = (try? WineRuntime.parseOptions(from: gameArgs).get()) ?? WineLaunchOptions()

        do {
            try fileManager.createDirectory(
                atPath: (prefix as NSString).deletingLastPathComponent,
                withIntermediateDirectories: true
            )
            try WineRuntime.prepareFonts(prefix: prefix, fileManager: fileManager)
            try WineRuntime.prepareConfigRegistry(prefix: prefix, options: options, fileManager: fileManager)
        } catch {
            throw WineRuntimeInstallError.ioFailed(error.localizedDescription)
        }

        let execute = runner ?? Self.defaultSupervisorRunner
        let cache = cacheDir(dataDir: dataDir)
        let baseEnv = resolvedBackend.environment(prefix: prefix, options: options, fileExists: fileExists)
        let totalSteps = pkg.assets.count

        for (index, asset) in pkg.assets.enumerated() {
            if Task.isCancelled { throw WineRuntimeInstallError.cancelled }

            let cachedPath = try await ensureCached(
                asset: asset,
                cacheDir: cache,
                transport: transport,
                fileManager: fileManager
            ) { stage in
                onProgress(WineRuntimeInstallProgress(
                    packageID: pkg.id,
                    stepIndex: index,
                    stepCount: totalSteps,
                    assetName: asset.filename,
                    stage: stage
                ))
            }

            if Task.isCancelled { throw WineRuntimeInstallError.cancelled }

            var stepEnv = baseEnv
            if index > 0 {
                stepEnv["TSUMIGEYA_WINE_APPEND_LOG"] = "1"
            }

            if asset.requiresDirectXExtract {
                let extractFolderName = "tsumigeya-dx9-\(UUID().uuidString.prefix(8))"
                let extractDir = (WinePrefixManager.driveCPath(for: prefix) as NSString)
                    .appendingPathComponent(extractFolderName)
                do {
                    try fileManager.createDirectory(atPath: extractDir, withIntermediateDirectories: true)
                } catch {
                    throw WineRuntimeInstallError.ioFailed(error.localizedDescription)
                }
                defer { try? fileManager.removeItem(atPath: extractDir) }

                onProgress(WineRuntimeInstallProgress(
                    packageID: pkg.id,
                    stepIndex: index,
                    stepCount: totalSteps,
                    assetName: asset.filename,
                    stage: .extracting
                ))

                let extractCmd = WineSupervisorCommand(
                    binary: binary,
                    arguments: [cachedPath, "/Q", "/T:C:\\\(extractFolderName)"],
                    cwd: (cachedPath as NSString).deletingLastPathComponent,
                    environment: stepEnv
                )
                let extractCode = try await execute(extractCmd)
                guard extractCode == 0 else {
                    if Task.isCancelled || extractCode == 143 { throw WineRuntimeInstallError.cancelled }
                    throw WineRuntimeInstallError.executionFailed(step: asset.filename, exitCode: extractCode)
                }

                if Task.isCancelled { throw WineRuntimeInstallError.cancelled }

                onProgress(WineRuntimeInstallProgress(
                    packageID: pkg.id,
                    stepIndex: index,
                    stepCount: totalSteps,
                    assetName: "DXSETUP.exe",
                    stage: .installing
                ))

                var installEnv = baseEnv
                installEnv["TSUMIGEYA_WINE_APPEND_LOG"] = "1"
                let dxsetup = (extractDir as NSString).appendingPathComponent("DXSETUP.exe")
                let installCmd = WineSupervisorCommand(
                    binary: binary,
                    arguments: [dxsetup] + asset.installArgs,
                    cwd: extractDir,
                    environment: installEnv
                )
                let installCode = try await execute(installCmd)
                guard asset.acceptedExitCodes.contains(installCode) else {
                    if Task.isCancelled || installCode == 143 { throw WineRuntimeInstallError.cancelled }
                    throw WineRuntimeInstallError.executionFailed(step: "DXSETUP.exe", exitCode: installCode)
                }
            } else {
                onProgress(WineRuntimeInstallProgress(
                    packageID: pkg.id,
                    stepIndex: index,
                    stepCount: totalSteps,
                    assetName: asset.filename,
                    stage: .installing
                ))

                let cmd = WineSupervisorCommand(
                    binary: binary,
                    arguments: [cachedPath] + asset.installArgs,
                    cwd: (cachedPath as NSString).deletingLastPathComponent,
                    environment: stepEnv
                )
                let code = try await execute(cmd)
                guard asset.acceptedExitCodes.contains(code) else {
                    if Task.isCancelled || code == 143 { throw WineRuntimeInstallError.cancelled }
                    throw WineRuntimeInstallError.executionFailed(step: asset.filename, exitCode: code)
                }
            }
        }

        do {
            try markInstalled(pkg, prefix: prefix, fileManager: fileManager)
        } catch {
            throw WineRuntimeInstallError.ioFailed(error.localizedDescription)
        }

        onProgress(WineRuntimeInstallProgress(
            packageID: pkg.id,
            stepIndex: totalSteps,
            stepCount: totalSteps,
            assetName: pkg.displayName,
            stage: .completed
        ))
    }

    #if os(macOS)
    private final class ProcessHandle: @unchecked Sendable {
        let process: Process
        init(_ process: Process) { self.process = process }
    }

    public static let defaultSupervisorRunner: CommandRunner = { command in
        let processBox = Mutex<ProcessHandle?>(nil)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: WineRuntimeInstallError.cancelled)
                    return
                }

                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = [WineRuntime.supervisor, command.binary] + command.arguments
                process.currentDirectoryURL = URL(fileURLWithPath: command.cwd)
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice

                var env = ProcessInfo.processInfo.environment
                if env["LANG"] == nil || env["LANG"] == "" {
                    env["LANG"] = "en_US.UTF-8"
                }
                env["TSUMIGEYA_LAUNCHED_BY"] = "native"
                env.merge(command.environment) { _, value in value }
                process.environment = env

                let resumed = Mutex(false)
                process.terminationHandler = { proc in
                    processBox.withLock { $0 = nil }
                    let shouldResume = resumed.withLock { flag -> Bool in
                        if flag { return false }
                        flag = true
                        return true
                    }
                    guard shouldResume else { return }
                    if Task.isCancelled || proc.terminationStatus == 143 {
                        continuation.resume(throwing: WineRuntimeInstallError.cancelled)
                    } else {
                        continuation.resume(returning: proc.terminationStatus)
                    }
                }

                processBox.withLock { $0 = ProcessHandle(process) }
                do {
                    try process.run()
                    if Task.isCancelled && process.isRunning {
                        process.terminate()
                    }
                } catch {
                    processBox.withLock { $0 = nil }
                    let shouldResume = resumed.withLock { flag -> Bool in
                        if flag { return false }
                        flag = true
                        return true
                    }
                    if shouldResume {
                        continuation.resume(throwing: WineRuntimeInstallError.ioFailed(error.localizedDescription))
                    }
                }
            }
        } onCancel: {
            processBox.withLock { handle in
                if let proc = handle?.process, proc.isRunning {
                    proc.terminate()
                }
            }
        }
    }
    #else
    public static let defaultSupervisorRunner: CommandRunner = { _ in
        throw WineRuntimeInstallError.ioFailed(L10n.string("当前平台不支持 Wine 运行时。"))
    }
    #endif
}
