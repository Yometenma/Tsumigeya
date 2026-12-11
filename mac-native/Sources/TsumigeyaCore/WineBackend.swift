import Foundation
#if os(macOS) && canImport(AppKit)
import AppKit
#endif

public enum WineBackendKind: String, CaseIterable, Sendable, Equatable {
    case managed
    case crossover
    case custom
}

public enum WineBackendSelection: String, CaseIterable, Sendable, Equatable {
    case `default`
    case managed
    case crossover
    case custom
}

public enum WineGraphicsBackend: String, CaseIterable, Sendable, Equatable {
    case auto
    case dxmt
    case wined3d
}

public enum WineSyncMode: String, CaseIterable, Sendable, Equatable {
    case msync
    case esync
    case off
}

public enum WineForceD3D11: String, CaseIterable, Sendable, Equatable {
    case auto
    case on
    case off
}

public enum WineVirtualDesktop: String, CaseIterable, Sendable, Equatable {
    case off
    case hd720 = "1280x720"
    case hd900 = "1600x900"
    case fhd1080 = "1920x1080"
    case xga768 = "1024x768"
    case svga600 = "800x600"

    public var resolution: String? {
        self == .off ? nil : rawValue
    }
}

public enum WineWindowsVersion: String, CaseIterable, Sendable, Equatable {
    case win10
    case win7
    case winxp
}

public enum WineLaunchPhase: String, Sendable, Equatable {
    case initializing
    case running
}

public struct WineLaunchOptions: Sendable, Equatable {
    public var backendSelection: WineBackendSelection
    public var graphicsBackend: WineGraphicsBackend
    public var syncMode: WineSyncMode
    public var forceD3D11: WineForceD3D11
    public var locale: String
    public var debugLog: Bool
    public var retinaMode: Bool
    public var virtualDesktop: WineVirtualDesktop
    public var windowsVersion: WineWindowsVersion
    public var bepInExCompat: Bool
    public var dllOverrides: [String]
    public var customEnvironment: [String: String]

    public init(
        backendSelection: WineBackendSelection = .default,
        graphicsBackend: WineGraphicsBackend = .auto,
        syncMode: WineSyncMode = .msync,
        forceD3D11: WineForceD3D11 = .auto,
        locale: String = WineRuntime.defaultLocale,
        debugLog: Bool = false,
        retinaMode: Bool = false,
        virtualDesktop: WineVirtualDesktop = .off,
        windowsVersion: WineWindowsVersion = .win10,
        bepInExCompat: Bool = false,
        dllOverrides: [String] = [],
        customEnvironment: [String: String] = [:]
    ) {
        self.backendSelection = backendSelection
        self.graphicsBackend = graphicsBackend
        self.syncMode = syncMode
        self.forceD3D11 = forceD3D11
        self.locale = locale
        self.debugLog = debugLog
        self.retinaMode = retinaMode
        self.virtualDesktop = virtualDesktop
        self.windowsVersion = windowsVersion
        self.bepInExCompat = bepInExCompat
        self.dllOverrides = dllOverrides
        self.customEnvironment = customEnvironment
    }
}

/// Wine 运行时后端抽象，支持内置托管、本机 CrossOver 与自定义外部 Wine。
public protocol WineBackend: Sendable {
    var kind: WineBackendKind { get }
    var id: String { get }
    var displayName: String { get }
    var version: String? { get }
    var wineBinaryPath: String { get }
    var wineserverPath: String { get }
    var dxmtLibraryPath: String? { get }

    func isAvailable(fileExists: (String) -> Bool) -> Bool
    func environment(
        prefix: String,
        options: WineLaunchOptions,
        fileExists: (String) -> Bool
    ) -> [String: String]
}

public extension WineBackend {
    var version: String? { nil }

    func isAvailable() -> Bool {
        isAvailable(fileExists: { FileManager.default.fileExists(atPath: $0) })
    }

    func environment(prefix: String, options: WineLaunchOptions) -> [String: String] {
        environment(prefix: prefix, options: options, fileExists: { FileManager.default.fileExists(atPath: $0) })
    }
}

public struct ManagedWineBackend: WineBackend, Sendable, Equatable {
    public let dataDir: String
    public let kind: WineBackendKind = .managed
    public let id = "managed"
    public let displayName = "Wine (Sikarugir + DXMT)"

    public init(dataDir: String) {
        self.dataDir = dataDir
    }

    public var wineDepDir: String {
        BinaryPaths.depsDir(dataDir, "wine", "wine")
    }

    public var frameworksDepDir: String {
        BinaryPaths.depsDir(dataDir, "wine", "frameworks")
    }

    public var dxmtDepDir: String {
        BinaryPaths.depsDir(dataDir, "wine", "dxmt")
    }

    public var dxmtBundlePath: String {
        wineDepDir + "/wswine-dxmt.bundle"
    }

    public var dxmtWineBinaryPath: String {
        dxmtBundlePath + "/bin/wine"
    }

    public var wineBinaryPath: String {
        Self.resolveWineBinary(in: wineDepDir)
    }

    public func resolveWineBinary(
        for options: WineLaunchOptions,
        prepareDXMT: Bool = false,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String {
        let baseBinary = Self.resolveWineBinary(in: wineDepDir, fileExists: fileExists)
        let wantsDXMT = options.graphicsBackend != .wined3d
        guard wantsDXMT,
              baseBinary.hasSuffix("/wswine.bundle/bin/wine"),
              Self.resolveDXMTPath(in: dxmtDepDir, fileExists: fileExists) != nil else {
            return baseBinary
        }
        if prepareDXMT {
            _ = try? ensureDXMTBundle()
        }
        if fileExists(dxmtWineBinaryPath), fileExists(Self.server(for: dxmtWineBinaryPath)) {
            return dxmtWineBinaryPath
        }
        return baseBinary
    }

    /// 将 DXMT builtin DLL/so 叠入 APFS 克隆的 `wswine-dxmt.bundle`，使 Wine 默认 builtin 搜索目录优先命中 DXMT，同时保留原版 `wswine.bundle` 供 WineD3D 回退。
    @discardableResult
    public func ensureDXMTBundle(fileManager: FileManager = .default) throws -> String? {
        let sourceBundle = wineDepDir + "/wswine.bundle"
        guard fileManager.fileExists(atPath: sourceBundle + "/bin/wine"),
              let dxmtRoot = Self.resolveDXMTPath(in: dxmtDepDir, fileExists: { fileManager.fileExists(atPath: $0) }) else {
            return nil
        }

        let wineMod = (try? fileManager.attributesOfItem(atPath: sourceBundle + "/bin/wine")[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let dxmtMod = (try? fileManager.attributesOfItem(atPath: dxmtRoot + "/x86_64-windows/d3d11.dll")[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let stamp = "\(sourceBundle)|\(Int(wineMod))|\(dxmtRoot)|\(Int(dxmtMod))\n"
        let stampPath = dxmtBundlePath + "/.tsumigeya-dxmt-stamp"
        if fileManager.fileExists(atPath: dxmtWineBinaryPath),
           (try? String(contentsOfFile: stampPath, encoding: .utf8)) == stamp {
            return dxmtBundlePath
        }

        let staging = wineDepDir + "/.wswine-dxmt-staging-" + UUID().uuidString
        defer { try? fileManager.removeItem(atPath: staging) }
        try fileManager.copyItem(atPath: sourceBundle, toPath: staging)

        for subdir in ["x86_64-windows", "x86_64-unix", "i386-windows"] {
            let srcDir = (dxmtRoot as NSString).appendingPathComponent(subdir)
            guard let items = try? fileManager.contentsOfDirectory(atPath: srcDir), !items.isEmpty else { continue }
            let dstDir = (staging as NSString).appendingPathComponent("lib/wine/\(subdir)")
            try fileManager.createDirectory(atPath: dstDir, withIntermediateDirectories: true)
            for item in items where !item.hasPrefix(".") {
                let src = (srcDir as NSString).appendingPathComponent(item)
                let dst = (dstDir as NSString).appendingPathComponent(item)
                if fileManager.fileExists(atPath: dst) {
                    try fileManager.removeItem(atPath: dst)
                }
                try fileManager.copyItem(atPath: src, toPath: dst)
            }
        }

        try stamp.write(toFile: staging + "/.tsumigeya-dxmt-stamp", atomically: true, encoding: .utf8)
        if fileManager.fileExists(atPath: dxmtBundlePath) {
            try fileManager.removeItem(atPath: dxmtBundlePath)
        }
        try fileManager.moveItem(atPath: staging, toPath: dxmtBundlePath)
        return dxmtBundlePath
    }

    /// 已有容器在 DXMT 与 WineD3D 间切换或首次升级时，同步 `system32`/`syswow64` 内的图形 DLL，免去重置容器。
    public static func syncGraphicsDLLs(
        forBinary binary: String,
        prefix: String,
        fileManager: FileManager = .default
    ) {
        let wineRoot = ((binary as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        let wineLib = (wineRoot as NSString).appendingPathComponent("lib/wine")
        let mappings: [(srcArch: String, dstSubdir: String, dlls: [String])] = [
            ("x86_64-windows", "drive_c/windows/system32", ["d3d10core.dll", "d3d11.dll", "dxgi.dll", "winemetal.dll"]),
            ("i386-windows", "drive_c/windows/syswow64", ["d3d10core.dll", "d3d11.dll", "dxgi.dll", "winemetal.dll"]),
        ]
        for mapping in mappings {
            let dstDir = (prefix as NSString).appendingPathComponent(mapping.dstSubdir)
            guard fileManager.fileExists(atPath: dstDir) else { continue }
            let srcDir = (wineLib as NSString).appendingPathComponent(mapping.srcArch)
            for dll in mapping.dlls {
                let src = (srcDir as NSString).appendingPathComponent(dll)
                let dst = (dstDir as NSString).appendingPathComponent(dll)
                guard fileManager.fileExists(atPath: src) else { continue }
                let srcSize = (try? fileManager.attributesOfItem(atPath: src)[.size] as? NSNumber)?.int64Value
                let dstSize = (try? fileManager.attributesOfItem(atPath: dst)[.size] as? NSNumber)?.int64Value
                if srcSize != nil && srcSize == dstSize { continue }
                try? fileManager.removeItem(atPath: dst)
                try? fileManager.copyItem(atPath: src, toPath: dst)
            }
        }
    }

    public var wineserverPath: String {
        Self.server(for: wineBinaryPath)
    }

    public var dxmtLibraryPath: String? {
        Self.resolveDXMTPath(in: dxmtDepDir)
    }

    public func isAvailable(
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Bool {
        let binary = Self.resolveWineBinary(in: wineDepDir, fileExists: fileExists)
        return fileExists(binary) && fileExists(Self.server(for: binary))
    }

    public static let protectedEnvironmentKeys: Set<String> = [
        "WINEPREFIX",
        "TSUMIGEYA_WINE_FRAMEWORKS",
        "DYLD_FALLBACK_LIBRARY_PATH",
        "DYLD_FALLBACK_FRAMEWORK_PATH",
    ]

    public static func mergedDLLOverrides(bepInExCompat: Bool, custom: [String]) -> String {
        var order: [String] = []
        var values: [String: String] = [:]

        func upsert(_ rawEntry: String) {
            for part in rawEntry.split(separator: ";") {
                let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, let eq = trimmed.firstIndex(of: "=") else { continue }
                let dll = trimmed[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
                let mode = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !dll.isEmpty, !mode.isEmpty else { continue }
                let key = dll.lowercased()
                if values[key] == nil {
                    order.append(key)
                }
                values[key] = "\(dll)=\(mode)"
            }
        }

        upsert("winemenubuilder.exe=d")
        if bepInExCompat {
            upsert("winhttp=n,b")
        }
        for entry in custom {
            upsert(entry)
        }
        return order.compactMap { values[$0] }.joined(separator: ";")
    }

    public static func baseEnvironment(
        prefix: String,
        options: WineLaunchOptions,
        protectedKeys: Set<String> = protectedEnvironmentKeys
    ) -> [String: String] {
        var extraDLLOverrides = options.dllOverrides
        if let rawEnvOverrides = options.customEnvironment["WINEDLLOVERRIDES"], !rawEnvOverrides.isEmpty {
            extraDLLOverrides.append(rawEnvOverrides)
        }

        var env: [String: String] = [
            "WINEPREFIX": prefix,
            "WINEDEBUG": options.debugLog ? "warn+all,err+all" : "err+all,fixme-all",
            "LANG": options.locale,
            "LC_ALL": options.locale,
            "WINEDLLOVERRIDES": mergedDLLOverrides(
                bepInExCompat: options.bepInExCompat,
                custom: extraDLLOverrides
            ),
        ]

        switch options.syncMode {
        case .msync:
            env["WINEMSYNC"] = "1"
        case .esync:
            env["WINEESYNC"] = "1"
        case .off:
            break
        }

        for (key, value) in options.customEnvironment {
            let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty,
                  trimmedKey != "WINEDLLOVERRIDES",
                  !protectedKeys.contains(trimmedKey) else { continue }
            env[trimmedKey] = value
        }

        return env
    }

    public func environment(
        prefix: String,
        options: WineLaunchOptions,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [String: String] {
        var env = Self.baseEnvironment(prefix: prefix, options: options)

        let useDXMT: Bool
        switch options.graphicsBackend {
        case .auto, .dxmt:
            useDXMT = true
        case .wined3d:
            useDXMT = false
        }

        let binary = Self.resolveWineBinary(in: wineDepDir, fileExists: fileExists)
        let wineRoot = ((binary as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        let wineLib = (wineRoot as NSString).appendingPathComponent("lib/wine")

        if let frameworksDir = Self.resolveFrameworksPath(in: frameworksDepDir, fileExists: fileExists) {
            // /bin/sh 受 macOS SIP 保护会剥离传入的 DYLD_*，经由非 DYLD 变量交由 supervisor.sh 内部导出。
            env["TSUMIGEYA_WINE_FRAMEWORKS"] = frameworksDir
            env["DYLD_FALLBACK_LIBRARY_PATH"] = "\(frameworksDir):/usr/lib"
            env["DYLD_FALLBACK_FRAMEWORK_PATH"] = frameworksDir
        }

        if useDXMT, let dxmtDir = Self.resolveDXMTPath(in: dxmtDepDir, fileExists: fileExists) {
            if fileExists(wineLib) {
                env["WINEDLLPATH"] = "\(dxmtDir):\(wineLib)"
            } else {
                env["WINEDLLPATH"] = dxmtDir
            }
        }

        return env
    }

    /// 定位 Sikarugir Template 内的共享 Frameworks 目录（供 `wineserver` 等加载 `@rpath/libinotify.0.dylib`）。
    public static func resolveFrameworksPath(
        in depDir: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        listDir: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
    ) -> String? {
        let direct = [
            depDir + "/Contents/Frameworks",
            depDir + "/Frameworks",
        ]
        for candidate in direct where fileExists(candidate + "/libinotify.0.dylib") {
            return candidate
        }
        for entry in listDir(depDir).sorted() where !entry.hasPrefix(".") {
            let sub = (depDir as NSString).appendingPathComponent(entry)
            let nested = sub + "/Contents/Frameworks"
            if fileExists(nested + "/libinotify.0.dylib") {
                return nested
            }
            if fileExists(sub + "/libinotify.0.dylib") {
                return sub
            }
        }
        return nil
    }

    public static func server(for binary: String) -> String {
        (binary as NSString).deletingLastPathComponent + "/wineserver"
    }

    /// 优先匹配 Sikarugir `wswine.bundle` 布局，兼容尚未更新的旧版 `Wine Devel.app`。
    public static func resolveWineBinary(
        in depDir: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String {
        let candidates = [
            depDir + "/wswine.bundle/bin/wine",
            depDir + "/Wine Devel.app/Contents/Resources/wine/bin/wine",
        ]
        for path in candidates where fileExists(path) {
            return path
        }
        return candidates[0]
    }

    /// 兼容扁平解压（`x86_64-unix/` 直接在根目录）与单层子目录解压。
    public static func resolveDXMTPath(
        in depDir: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        listDir: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
    ) -> String? {
        if hasDXMTArtifacts(in: depDir, fileExists: fileExists) {
            return depDir
        }
        for entry in listDir(depDir).sorted() where !entry.hasPrefix(".") {
            let sub = (depDir as NSString).appendingPathComponent(entry)
            if hasDXMTArtifacts(in: sub, fileExists: fileExists) {
                return sub
            }
        }
        return nil
    }

    public static func hasDXMTArtifacts(
        in dir: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Bool {
        fileExists(dir + "/x86_64-unix/winemetal.so")
            && fileExists(dir + "/x86_64-windows/d3d11.dll")
            && fileExists(dir + "/x86_64-windows/dxgi.dll")
    }
}

/// 仅在用户本机已安装 CrossOver 时作为可选外部后端调用，不复制或分发任何闭源组件。
public struct CrossOverWineBackend: WineBackend, Sendable, Equatable {
    public let appPath: String
    public let version: String?
    public let appName: String?
    public let kind: WineBackendKind = .crossover
    public let id = "crossover"

    public static let bundleIdentifiers: [String] = [
        "com.codeweavers.CrossOver",
        "com.codeweavers.CrossOverPreview",
        "com.codeweavers.CrossOver.Preview",
    ]

    public init(
        appPath: String = "/Applications/CrossOver.app",
        version: String? = nil,
        appName: String? = nil
    ) {
        self.appPath = appPath
        self.version = version
        self.appName = appName
    }

    public var displayName: String {
        let baseName: String = {
            if let appName {
                let trimmed = appName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
            let bundleBase = ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
            if !bundleBase.isEmpty, bundleBase.lowercased().contains("crossover") {
                return bundleBase
            }
            return "CrossOver"
        }()
        if let version, !version.isEmpty {
            if baseName.localizedCaseInsensitiveContains(version) {
                return baseName
            }
            return "\(baseName) \(version)"
        }
        return baseName
    }

    public var crossOverRootPath: String {
        (appPath as NSString).appendingPathComponent("Contents/SharedSupport/CrossOver")
    }

    public var wineLoaderPath: String {
        (crossOverRootPath as NSString).appendingPathComponent("bin/wineloader")
    }

    public var wineWrapperPath: String {
        (crossOverRootPath as NSString).appendingPathComponent("bin/wine")
    }

    /// 优先调用真正的 Mach-O `bin/wineloader` 以直接识别独立 `WINEPREFIX`，避免 `bin/wine` 包装脚本强找 CrossOver 默认瓶子。
    public var wineBinaryPath: String {
        resolveWineBinary()
    }

    public func resolveWineBinary(
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String {
        if fileExists(wineLoaderPath) {
            return wineLoaderPath
        }
        return wineWrapperPath
    }

    public var wineserverPath: String {
        (crossOverRootPath as NSString).appendingPathComponent("bin/wineserver")
    }

    public var dxmtLibraryPath: String? { nil }

    public func isAvailable(
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Bool {
        let binary = resolveWineBinary(fileExists: fileExists)
        return fileExists(binary) && fileExists(wineserverPath)
    }

    public func environment(
        prefix: String,
        options: WineLaunchOptions,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [String: String] {
        var env = ManagedWineBackend.baseEnvironment(prefix: prefix, options: options)
        env["CX_ROOT"] = crossOverRootPath
        let libPaths = [
            (crossOverRootPath as NSString).appendingPathComponent("lib"),
            (crossOverRootPath as NSString).appendingPathComponent("lib64"),
        ].filter(fileExists)
        if !libPaths.isEmpty {
            let joined = libPaths.joined(separator: ":")
            env["TSUMIGEYA_WINE_FRAMEWORKS"] = joined
            env["DYLD_FALLBACK_LIBRARY_PATH"] = "\(joined):/usr/lib"
        }
        return env
    }

    public static func defaultLaunchServicesPaths() -> [String] {
        #if os(macOS) && canImport(AppKit)
        var urls: [URL] = []
        for bundleID in bundleIdentifiers {
            urls.append(contentsOf: NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID))
        }
        return urls
            .filter(\.isFileURL)
            .map { $0.standardizedFileURL.path }
            .filter { !isTrashedPath($0) }
            .sorted { lhs, rhs in
                let lInApps = lhs.hasPrefix("/Applications/") || lhs.contains("/Applications/")
                let rInApps = rhs.hasPrefix("/Applications/") || rhs.contains("/Applications/")
                if lInApps != rInApps { return lInApps }
                return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedAscending
            }
        #else
        return []
        #endif
    }

    private static func isTrashedPath(_ path: String) -> Bool {
        let components = URL(fileURLWithPath: path).pathComponents
        return components.contains(".Trash") || components.contains(".Trashes")
    }

    public static func defaultSearchPaths(
        homeDirectory: String = NSHomeDirectory(),
        listDir: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] },
        launchServicesPaths: () -> [String] = defaultLaunchServicesPaths
    ) -> [String] {
        let userApps = (homeDirectory as NSString).appendingPathComponent("Applications")
        let appDirs = ["/Applications", userApps]
        var ordered: [String] = [
            "/Applications/CrossOver.app",
            (userApps as NSString).appendingPathComponent("CrossOver.app"),
            "/Applications/CrossOver Preview.app",
            (userApps as NSString).appendingPathComponent("CrossOver Preview.app"),
        ]

        // 扫描 /Applications 与 ~/Applications 下的 CrossOver 变体（Preview / Beta / 带版本号等）。
        for dir in appDirs {
            let matches = listDir(dir)
                .filter { entry in
                    let lower = entry.lowercased()
                    return lower.hasSuffix(".app") && lower.contains("crossover")
                }
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            for name in matches {
                ordered.append((dir as NSString).appendingPathComponent(name))
            }
        }

        // Launch Services 兜底：识别放在子目录、外置盘或改过名的 CrossOver / CrossOver Preview。
        ordered.append(contentsOf: launchServicesPaths().filter { !isTrashedPath($0) })

        var seen = Set<String>()
        var result: [String] = []
        for raw in ordered {
            let normalized = URL(fileURLWithPath: raw).standardizedFileURL.path
            if seen.insert(normalized).inserted {
                result.append(normalized)
            }
        }
        return result
    }

    public static func detect(
        searchPaths: [String] = defaultSearchPaths(),
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        readPlist: (String) -> [String: Any]? = { NSDictionary(contentsOfFile: $0) as? [String: Any] }
    ) -> CrossOverWineBackend? {
        for appPath in searchPaths {
            let candidate = CrossOverWineBackend(appPath: appPath)
            guard candidate.isAvailable(fileExists: fileExists) else { continue }
            let plistPath = (appPath as NSString).appendingPathComponent("Contents/Info.plist")
            let info = readPlist(plistPath)
            let version = (info?["CFBundleShortVersionString"] as? String)
                ?? (info?["CFBundleVersion"] as? String)
            let bundleBase = ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension
            let plistName = ((info?["CFBundleDisplayName"] as? String) ?? (info?["CFBundleName"] as? String))?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // Preview 等变体的 Info.plist 可能仍写通用 "CrossOver"，优先保留更具体的 .app 名称。
            let resolvedAppName: String? = {
                if !bundleBase.isEmpty,
                   bundleBase.lowercased().contains("crossover"),
                   bundleBase.caseInsensitiveCompare("CrossOver") != .orderedSame {
                    return bundleBase
                }
                if let plistName, !plistName.isEmpty {
                    return plistName
                }
                if !bundleBase.isEmpty, bundleBase.lowercased().contains("crossover") {
                    return bundleBase
                }
                return nil
            }()
            return CrossOverWineBackend(appPath: appPath, version: version, appName: resolvedAppName)
        }
        return nil
    }
}

public struct CustomWineBackend: WineBackend, Sendable, Equatable {
    public enum Validation: Sendable, Equatable {
        case empty
        case valid(wineBinary: String, wineserver: String)
        case missingWine(expectedPath: String)
        case missingWineserver(expectedPath: String)
        case notExecutable(path: String)
    }

    public let configuredPath: String
    public let kind: WineBackendKind = .custom
    public let id = "custom"
    public let version: String? = nil
    public var displayName: String { L10n.string("自定义外部 Wine") }

    public init(configuredPath: String) {
        self.configuredPath = configuredPath.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var wineBinaryPath: String {
        Self.resolveWineBinary(from: configuredPath)
    }

    public var wineserverPath: String {
        let binary = wineBinaryPath
        guard !binary.isEmpty else { return "" }
        return ManagedWineBackend.server(for: binary)
    }

    public var dxmtLibraryPath: String? { nil }

    public func isAvailable(
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Bool {
        let binary = Self.resolveWineBinary(from: configuredPath, fileExists: fileExists)
        guard !binary.isEmpty else { return false }
        return fileExists(binary) && fileExists(ManagedWineBackend.server(for: binary))
    }

    public func environment(
        prefix: String,
        options: WineLaunchOptions,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [String: String] {
        _ = fileExists
        return ManagedWineBackend.baseEnvironment(prefix: prefix, options: options)
    }

    /// 接受 bin 目录、Wine 根目录、.app/.bundle 或直接指向 wine 可执行文件。
    public static func resolveWineBinary(
        from rawPath: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let normalized = URL(fileURLWithPath: expanded).standardizedFileURL.path
        let last = (normalized as NSString).lastPathComponent.lowercased()

        if (last == "wine" || last == "wine64") && fileExists(normalized) {
            return normalized
        }

        let candidates = [
            (normalized as NSString).appendingPathComponent("wine"),
            (normalized as NSString).appendingPathComponent("wine64"),
            (normalized as NSString).appendingPathComponent("bin/wine"),
            (normalized as NSString).appendingPathComponent("bin/wine64"),
            (normalized as NSString).appendingPathComponent("Contents/Resources/wine/bin/wine"),
            (normalized as NSString).appendingPathComponent("Contents/SharedSupport/CrossOver/bin/wine"),
        ]
        for candidate in candidates where fileExists(candidate) {
            return candidate
        }
        if last == "wine" || last == "wine64" {
            return normalized
        }
        return candidates[0]
    }

    public static func validate(
        path rawPath: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> Validation {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        let binary = resolveWineBinary(from: trimmed, fileExists: fileExists)
        guard fileExists(binary) else {
            return .missingWine(expectedPath: binary)
        }
        guard isExecutable(binary) else {
            return .notExecutable(path: binary)
        }
        let server = ManagedWineBackend.server(for: binary)
        guard fileExists(server) else {
            return .missingWineserver(expectedPath: server)
        }
        guard isExecutable(server) else {
            return .notExecutable(path: server)
        }
        return .valid(wineBinary: binary, wineserver: server)
    }
}

public struct WineBackendConfiguration: Sendable, Equatable {
    public var defaultBackend: WineBackendKind
    public var customPath: String
    public var crossOverSearchPaths: [String]?

    public init(
        defaultBackend: WineBackendKind = .managed,
        customPath: String = "",
        crossOverSearchPaths: [String]? = nil
    ) {
        self.defaultBackend = defaultBackend
        self.customPath = customPath
        self.crossOverSearchPaths = crossOverSearchPaths
    }

    public static func from(settings: [String: JSONValue]) -> WineBackendConfiguration {
        let rawDefault = SettingsDefaults.string(.wineDefaultBackend, from: settings)
        let defaultKind = WineBackendKind(rawValue: rawDefault) ?? .managed
        let customPath = SettingsDefaults.string(.wineCustomPath, from: settings)
        return WineBackendConfiguration(defaultBackend: defaultKind, customPath: customPath)
    }
}

public enum WineBackendResolver {
    public static func resolveKind(
        globalDefault: WineBackendKind,
        gameSelection: WineBackendSelection
    ) -> WineBackendKind {
        switch gameSelection {
        case .default: return globalDefault
        case .managed: return .managed
        case .crossover: return .crossover
        case .custom: return .custom
        }
    }

    public static func gameSelection(from gameArgs: [String: JSONValue]?) -> WineBackendSelection {
        guard let raw = gameArgs?["wineBackend"]?.stringValue,
              let parsed = WineBackendSelection(rawValue: raw) else {
            return .default
        }
        return parsed
    }

    public static func resolve(
        dataDir: String,
        configuration: WineBackendConfiguration = WineBackendConfiguration(),
        gameSelection: WineBackendSelection = .default,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        readPlist: (String) -> [String: Any]? = { NSDictionary(contentsOfFile: $0) as? [String: Any] }
    ) -> any WineBackend {
        let effective = resolveKind(globalDefault: configuration.defaultBackend, gameSelection: gameSelection)
        switch effective {
        case .managed:
            return ManagedWineBackend(dataDir: dataDir)
        case .crossover:
            let paths = configuration.crossOverSearchPaths ?? CrossOverWineBackend.defaultSearchPaths()
            return CrossOverWineBackend.detect(searchPaths: paths, fileExists: fileExists, readPlist: readPlist)
                ?? CrossOverWineBackend(appPath: paths.first ?? "/Applications/CrossOver.app", version: nil)
        case .custom:
            return CustomWineBackend(configuredPath: configuration.customPath)
        }
    }
}
