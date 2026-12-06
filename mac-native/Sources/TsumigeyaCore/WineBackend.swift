import Foundation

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

/// Wine 运行时后端抽象，便于后续接入外部 CrossOver 或自定义 Wine。
public protocol WineBackend: Sendable {
    var id: String { get }
    var displayName: String { get }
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

public struct ManagedWineBackend: WineBackend, Sendable, Equatable {
    public let dataDir: String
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

    public var wineBinaryPath: String {
        Self.resolveWineBinary(in: wineDepDir)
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

    public func environment(
        prefix: String,
        options: WineLaunchOptions,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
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
            "WINEDLLOVERRIDES": Self.mergedDLLOverrides(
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

        for (key, value) in options.customEnvironment {
            let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty,
                  trimmedKey != "WINEDLLOVERRIDES",
                  !Self.protectedEnvironmentKeys.contains(trimmedKey) else { continue }
            env[trimmedKey] = value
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
