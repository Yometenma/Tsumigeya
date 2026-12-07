import Foundation
#if canImport(Darwin)
import Darwin
#endif

public enum WinePrefixManager {
    public static let sidecarSuffixes: [String] = [
        ".last-launch.log",
        ".exit",
        ".phase",
        ".fonts.reg",
        ".config.reg",
        ".config.reg.applied",
        ".runtimes.json",
    ]

    public static func driveCPath(for prefix: String) -> String {
        (prefix as NSString).appendingPathComponent("drive_c")
    }

    public static func isInitialized(prefix: String, fileManager: FileManager = .default) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: driveCPath(for: prefix), isDirectory: &isDir) && isDir.boolValue
    }

    /// 仅允许操作 `<dataDir>/wine-prefixes/<64位hex>` 及非内置后端隔离前缀，防止误删其他目录。
    public static func isSafeManagedPrefix(_ prefix: String, in dataDir: String) -> Bool {
        let root = URL(fileURLWithPath: dataDir)
            .appendingPathComponent("wine-prefixes")
            .standardizedFileURL.path
        let target = URL(fileURLWithPath: prefix).standardizedFileURL.path
        let parent = (target as NSString).deletingLastPathComponent
        let name = (target as NSString).lastPathComponent
        guard parent == root else { return false }

        let hexPart: Substring
        if name.count == 64 {
            hexPart = name[...]
        } else {
            let allowedSuffixes = WineBackendKind.allCases
                .filter { $0 != .managed }
                .map { "-\($0.rawValue)" }
            guard let matched = allowedSuffixes.first(where: { name.hasSuffix($0) }) else {
                return false
            }
            let stem = name.dropLast(matched.count)
            guard stem.count == 64 else { return false }
            hexPart = stem
        }
        return hexPart.unicodeScalars.allSatisfy { scalar in
            (scalar >= "0" && scalar <= "9") || (scalar >= "a" && scalar <= "f")
        }
    }

    public static func allPrefixes(dataDir: String, folder: String, gameID: String = "") -> [String] {
        WineBackendKind.allCases.map {
            WineRuntime.prefix(dataDir: dataDir, folder: folder, gameID: gameID, backendID: $0.rawValue)
        }
    }

    /// 只读探测目标 `WINEPREFIX` 对应的 `wineserver` 是否仍持有锁文件，不启动任何子进程。
    public static func isPrefixServerRunning(prefix: String) -> Bool {
        #if canImport(Darwin)
        guard let lockPath = serverLockPath(for: prefix) else { return false }
        let fd = open(lockPath, O_RDONLY)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var lock = flock()
        lock.l_type = Int16(F_WRLCK)
        lock.l_whence = Int16(SEEK_SET)
        lock.l_start = 0
        lock.l_len = 0
        guard fcntl(fd, F_GETLK, &lock) == 0 else { return false }
        return lock.l_type != Int16(F_UNLCK)
        #else
        _ = prefix
        return false
        #endif
    }

    #if canImport(Darwin)
    public static func serverLockPath(for prefix: String) -> String? {
        var st = stat()
        guard stat(prefix, &st) == 0 else { return nil }
        let devHex = String(UInt64(UInt32(bitPattern: st.st_dev)), radix: 16)
        let inoHex = String(UInt64(st.st_ino), radix: 16)
        return "/tmp/.wine-\(getuid())/server-\(devHex)-\(inoHex)/lock"
    }
    #endif

    /// 统计单个容器目录及附属文件的磁盘占用（字节）；跳过符号链接避免循环或跨出容器。
    public static func diskUsage(
        prefix: String,
        cancelled: () -> Bool = { false },
        fileManager: FileManager = .default
    ) -> Int64 {
        var total: Int64 = 0
        var isDir: ObjCBool = false

        if fileManager.fileExists(atPath: prefix, isDirectory: &isDir), isDir.boolValue {
            let rootURL = URL(fileURLWithPath: prefix)
            let keys: Set<URLResourceKey> = [
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .fileAllocatedSizeKey,
                .totalFileAllocatedSizeKey,
                .fileSizeKey,
            ]
            if let enumerator = fileManager.enumerator(
                at: rootURL,
                includingPropertiesForKeys: Array(keys),
                options: [],
                errorHandler: nil
            ) {
                for case let fileURL as URL in enumerator {
                    if cancelled() { return total }
                    guard let values = try? fileURL.resourceValues(forKeys: keys) else { continue }
                    if values.isSymbolicLink == true {
                        enumerator.skipDescendants()
                        continue
                    }
                    guard values.isRegularFile == true else { continue }
                    let size = values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0
                    total += Int64(max(0, size))
                }
            }
        }

        for suffix in sidecarSuffixes {
            if cancelled() { return total }
            let sidecar = prefix + suffix
            if let attrs = try? fileManager.attributesOfItem(atPath: sidecar),
               let size = attrs[.size] as? NSNumber {
                total += size.int64Value
            }
        }
        return total
    }

    public static func isPrefixShared(
        prefix: String,
        excludingGameID: String,
        in map: GameMap,
        dataDir: String
    ) -> Bool {
        let normalizedTarget = URL(fileURLWithPath: prefix).standardizedFileURL.path
        for (id, record) in map.games where id != excludingGameID {
            let folder = DetectPath.gameDirForFiles(record.gamePath)
            for other in allPrefixes(dataDir: dataDir, folder: folder, gameID: record.wineEnvironmentIdentity) {
                if URL(fileURLWithPath: other).standardizedFileURL.path == normalizedTarget {
                    return true
                }
            }
        }
        return false
    }

    /// 温和停止目标容器内可能残留的 wineserver，避免删除或重置时文件被占用。
    public static func stopPrefixServer(
        prefix: String,
        backend: any WineBackend,
        timeoutSeconds: TimeInterval = 5.0,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) {
        #if os(macOS)
        let serverPath = backend.wineserverPath
        guard fileExists(serverPath) else { return }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: serverPath)
        process.arguments = ["-k"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        var env = ProcessInfo.processInfo.environment
        let wineEnv = backend.environment(prefix: prefix, options: WineLaunchOptions(), fileExists: fileExists)
        env.merge(wineEnv) { _, new in new }
        process.environment = env

        do {
            try process.run()
        } catch {
            return
        }

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
        }
        #endif
    }

    /// 删除指定游戏的 Wine 容器目录及全部附属文件。
    public static func removePrefix(
        dataDir: String,
        folder: String,
        gameID: String = "",
        backend: (any WineBackend)? = nil,
        fileManager: FileManager = .default
    ) throws {
        let target = WineRuntime.prefix(dataDir: dataDir, folder: folder, gameID: gameID)
        try removePrefix(at: target, dataDir: dataDir, backend: backend, fileManager: fileManager)
    }

    public static func removePrefix(
        at prefix: String,
        dataDir: String,
        backend: (any WineBackend)? = nil,
        fileManager: FileManager = .default
    ) throws {
        guard isSafeManagedPrefix(prefix, in: dataDir) else {
            throw LibraryIntake.Failure(L10n.string("目标路径不是受管理的 Wine 容器，已拒绝删除。"))
        }

        let resolvedBackend: any WineBackend = backend ?? WineRuntime.backend(dataDir: dataDir)
        stopPrefixServer(prefix: prefix, backend: resolvedBackend, fileExists: { fileManager.fileExists(atPath: $0) })

        if fileManager.fileExists(atPath: prefix) {
            try fileManager.removeItem(atPath: prefix)
        }
        for suffix in sidecarSuffixes {
            let sidecar = prefix + suffix
            if fileManager.fileExists(atPath: sidecar) {
                try fileManager.removeItem(atPath: sidecar)
            }
        }
    }

    /// 为补丁、汉化包或 DLC 安装器构造在当前游戏容器内运行的计划。
    public static func planAuxiliaryExecutable(
        executablePath: String,
        dataDir: String,
        folder: String,
        gameID: String,
        gameArgs: [String: JSONValue],
        backend: (any WineBackend)? = nil,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Result<LaunchPlan, LaunchFailure> {
        let resolvedBackend: any WineBackend = backend ?? WineRuntime.backend(dataDir: dataDir)
        let binary: String
        if let managed = resolvedBackend as? ManagedWineBackend {
            binary = ManagedWineBackend.resolveWineBinary(in: managed.wineDepDir, fileExists: fileExists)
        } else if let custom = resolvedBackend as? CustomWineBackend {
            binary = CustomWineBackend.resolveWineBinary(from: custom.configuredPath, fileExists: fileExists)
        } else {
            binary = resolvedBackend.wineBinaryPath
        }
        guard !binary.isEmpty, fileExists(binary), fileExists(WineRuntime.server(for: binary)) else {
            return .failure(.engineBinaryMissing(binary: binary))
        }

        guard fileExists(executablePath) else {
            return .failure(.spawnFailed(message: L10n.string("选择的程序文件不存在。")))
        }

        let ext = DetectPath.pathExtLower(executablePath)
        let args: [String]
        if ext == "msi" {
            args = ["msiexec", "/i", executablePath]
        } else if WineRuntime.isExecutable(executablePath) {
            args = [executablePath]
        } else {
            return .failure(.spawnFailed(message: L10n.string("请选择有效的 Windows 安装程序（.exe 或 .msi）。")))
        }

        let options: WineLaunchOptions
        switch WineRuntime.parseOptions(from: gameArgs) {
        case .success(let parsed): options = parsed
        case .failure: options = WineLaunchOptions()
        }

        let prefix = WineRuntime.prefix(
            dataDir: dataDir,
            folder: folder,
            gameID: gameID,
            backendID: resolvedBackend.id
        )
        let env = resolvedBackend.environment(prefix: prefix, options: options, fileExists: fileExists)
        let cwd = (executablePath as NSString).deletingLastPathComponent

        return .success(LaunchPlan(
            binary: binary,
            args: args,
            cwd: cwd,
            engine: "wine",
            environment: env,
            wineOptions: options
        ))
    }
}
