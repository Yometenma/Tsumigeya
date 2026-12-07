// 引擎依赖的安装 / 更新 / 卸载编排。
// 依赖表顺序即安装顺序（进度条先动主二进制）。
// `keepSingleDir` 决定解压后是否保留 zip 顶层目录：默认保留，只有显式 false 才拍平。
// 依赖名可带层级（`version/v0.106.1`），与 zip 顶层目录名天然不同，靠目录名猜会少一层、二进制找不到。
// 更新时多版本依赖原样搬回（`.update-preserve/`，成功失败都搬），并先清空非多版本依赖的 deps 子目录，
// 否则新 manifest 会配旧二进制。可选依赖失败只记警告并跳过，不拖垮整体安装。
import Foundation
import CryptoKit

// MARK: - 依赖描述

/// manifest 里的一个依赖（`dependencies[name]`）。
public struct DependencySpec: Sendable {
    /// 各架构的下载地址：`["x86_64": {link, unzip}, "arm64": {...}]`
    public var builds: [String: DependencyBuild]
    /// 可选依赖：下载失败不中断整个安装。
    public var optional: Bool
    /// 解压后是否保留单层目录。默认 true（保留），显式 false 才拍平。
    public var keepSingleDir: Bool

    public init(
        builds: [String: DependencyBuild], optional: Bool = false,
        keepSingleDir: Bool = true
    ) {
        self.builds = builds
        self.optional = optional
        self.keepSingleDir = keepSingleDir
    }
}

/// 某个架构的下载信息。
public struct DependencyBuild: Sendable {
    public var link: String
    /// 下完是否要解压（zip / tar.gz 类要，裸二进制不要）。
    public var unzip: Bool
    public var sha256: String?

    public init(link: String, unzip: Bool, sha256: String? = nil) {
        self.link = link
        self.unzip = unzip
        self.sha256 = sha256
    }
}

// MARK: - 进度

/// 安装进度事件。
public enum InstallProgress: Sendable {
    /// 阶段切换。`key` 对应 i18n key（`progress.prepare` / `progress.extracting` / `progress.done` / `progress.download`）。
    case step(key: String, label: String, phase: String)
    /// 字节进度。`total` 可能为 nil（服务器没给 content-length）。
    case download(name: String, received: Int64, total: Int64?)
}

// MARK: - 错误

public enum InstallError: Error, Sendable, Equatable {
    case moduleMissing(module: String)
    case invalidManifest(module: String, reason: String)
    case dependencyMissing(dependency: String, module: String)
    case download(dependency: String, url: String, reason: String)
    case extract(dependency: String, reason: String)
    case unsafeArchive
    case invalidDependency(name: String)
    case cancelled

    /// 给人看的中文说明。
    public var message: String {
        switch self {
        case .moduleMissing(let m):
            return String(format: L10n.string("引擎「%@」的 manifest 不存在，需要先安装。"), "\(m)")
        case .invalidManifest(let m, let r):
            return String(format: L10n.string("引擎「%@」的 manifest 格式损坏：%@"), "\(m)", "\(r)")
        case .dependencyMissing(let d, let m):
            return String(format: L10n.string("引擎「%@」的定义里没有依赖「%@」。"), "\(m)", "\(d)")
        case .download(let d, let u, let r):
            return String(format: L10n.string("下载「%@」失败：%@\n地址：%@"), "\(d)", "\(r)", "\(u)")
        case .extract(let d, let r):
            return String(format: L10n.string("解压「%@」失败：%@"), "\(d)", "\(r)")
        case .unsafeArchive:
            return L10n.string("压缩包里的路径不安全，已拒绝解压。")
        case .invalidDependency(let n):
            return String(format: L10n.string("依赖名不合法：%@"), "\(n)")
        case .cancelled:
            return L10n.string("操作已取消。")
        }
    }
}

// MARK: - 依赖名校验

public enum DependencyPath {

    /// 校验依赖名并转成可用相对路径。名字可带 `/`（斜杠即子目录），
    /// 因此要拒绝 `..`、绝对路径、盘符与控制字符。
    public static func safe(_ name: String) throws -> String {
        guard !name.isEmpty else { throw InstallError.invalidDependency(name: name) }
        // 控制字符
        if name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) {
            throw InstallError.invalidDependency(name: name)
        }
        // 绝对路径 / 盘符
        if name.hasPrefix("/") || name.hasPrefix("\\") {
            throw InstallError.invalidDependency(name: name)
        }
        if name.count >= 2 {
            let chars = Array(name)
            if chars[1] == ":" && chars[0].isLetter {
                throw InstallError.invalidDependency(name: name)
            }
        }
        // 反斜杠（Windows 风格路径穿越）
        if name.contains("\\") { throw InstallError.invalidDependency(name: name) }
        // .. 段
        if name.split(separator: "/").contains("..") {
            throw InstallError.invalidDependency(name: name)
        }
        return name
    }

    /// 是不是「多版本」依赖：判据是名字里有 `version/` 段，而不是目录名里带数字
    /// （后者会把 `soundfont/gmgsx-plus.sf2` 之类误判）。
    public static func isMultiVersion(_ name: String) -> Bool {
        name.hasPrefix("version/") || name.contains("/version/")
    }
}

// MARK: - 安装器

/// 一次安装/更新需要的外部能力（注入用，便于单测替换）。
/// `@unchecked Sendable`：`FileManager` 未标注 Sendable，但实例方法可并发调用，
/// 且本 struct 的字段创建后不再变更。
public struct InstallEnvironment: @unchecked Sendable {
    /// 下载 `url` 到 `destination`，可选地报告字节进度。
    ///
    /// - Returns: 下载的字节数
    public var download: @Sendable (
        _ url: String,
        _ destination: String,
        _ onProgress: (@Sendable (Int64, Int64?) -> Void)?
    ) async throws -> Int64
    /// 解压 `archive` 到 `destination`。
    public var extract: @Sendable (String, String) throws -> Void
    /// 文件操作（便于单测换假实现时不用真建目录）。
    public var fileManager: FileManager

    public init(
        download: @escaping @Sendable (
            _ url: String,
            _ destination: String,
            _ onProgress: (@Sendable (Int64, Int64?) -> Void)?
        ) async throws -> Int64,
        extract: @escaping @Sendable (String, String) throws -> Void,
        fileManager: FileManager = .default
    ) {
        self.download = download
        self.extract = extract
        self.fileManager = fileManager
    }
}

public enum EngineInstaller {

    /// 安装引擎依赖：Wine 先校验宿主与 Rosetta 并在暂存目录验证 `--version` 后再替换正式目录，失败保留原运行时。
    public static func install(
        root: String,
        dependencies: [(name: String, spec: DependencySpec)],
        env: InstallEnvironment,
        arch: String,
        acceptRosettaLicense: Bool = false,
        onProgress: (@Sendable (InstallProgress) -> Void)? = nil
    ) async throws -> [String] {
        if (root as NSString).lastPathComponent == "wine" {
            try await Task.detached { try WineRuntime.prepareHost(arch: arch, acceptRosettaLicense: acceptRosettaLicense) }.value
        }
        let depsRoot = (root as NSString).appendingPathComponent("deps")
        var installed: [String] = []

        for (name, spec) in dependencies {
            let depRelative: String
            do {
                depRelative = try DependencyPath.safe(name)
            } catch {
                throw error
            }
            let finalDir = (depsRoot as NSString).appendingPathComponent(depRelative)
            let isWineModule = (root as NSString).lastPathComponent == "wine"
            let managedWine = isWineModule && name == "wine"
            let managedFrameworks = isWineModule && name == "frameworks"
            let managedDXMT = isWineModule && name == "dxmt"
            let stagedSwap = managedWine || managedFrameworks || managedDXMT
            let depDir = stagedSwap ? depsRoot + "/.\(name)-install-" + UUID().uuidString : finalDir
            defer { if stagedSwap { try? env.fileManager.removeItem(atPath: depDir) } }

            // 建目录
            do {
                try env.fileManager.createDirectory(
                    atPath: depDir, withIntermediateDirectories: true)
            } catch {
                throw InstallError.extract(dependency: name, reason: error.localizedDescription)
            }

            // 选对应架构的下载地址
            guard let build = pickBuild(spec: spec, arch: arch) else {
                if spec.optional { continue }
                throw InstallError.dependencyMissing(dependency: name, module: root)
            }

            let archiveName = Self.archiveName(from: build.link)
            let archivePath = (depDir as NSString).appendingPathComponent(archiveName)

            safeProgress(onProgress, .step(key: "progress.download", label: name, phase: "download"))
            do {
                let byteProgress: @Sendable (Int64, Int64?) -> Void = { received, total in
                    safeProgress(onProgress, .download(name: name, received: received, total: total))
                }
                _ = try await env.download(build.link, archivePath, byteProgress)
            } catch {
                if spec.optional { continue }
                throw InstallError.download(
                    dependency: name, url: build.link,
                    reason: (error as? InstallError)?.message ?? error.localizedDescription)
            }

            if let expected = build.sha256 {
                let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: archivePath))
                defer { try? handle.close() }
                var hash = CryptoKit.SHA256()
                while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                    try Task.checkCancellation()
                    hash.update(data: chunk)
                }
                let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
                guard actual == expected.lowercased() else {
                    throw InstallError.download(dependency: name, url: build.link, reason: L10n.string("下载文件的 SHA-256 校验失败，未解压或运行。请重新安装。"))
                }
            }

            if build.unzip, env.fileManager.fileExists(atPath: archivePath) {
                safeProgress(onProgress, .step(key: "progress.extracting", label: name, phase: "extracting"))
                do {
                    try env.extract(archivePath, depDir)
                } catch {
                    throw InstallError.extract(
                        dependency: name,
                        reason: (error as? InstallError)?.message ?? error.localizedDescription)
                }
            }

            if managedWine {
                try Task.checkCancellation()
                let wine = ManagedWineBackend.resolveWineBinary(
                    in: depDir, fileExists: { env.fileManager.fileExists(atPath: $0) })
                let server = WineRuntime.server(for: wine)
                guard env.fileManager.isExecutableFile(atPath: wine), env.fileManager.isExecutableFile(atPath: server) else {
                    throw InstallError.extract(dependency: name, reason: L10n.string("Wine 包缺少可执行的 wine 或 wineserver，原有运行时未替换。"))
                }
                #if os(macOS)
                try await Task.detached {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: wine)
                    process.arguments = ["--version"]
                    process.standardInput = FileHandle.nullDevice
                    process.standardOutput = FileHandle.nullDevice
                    process.standardError = FileHandle.nullDevice
                    try process.run()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0 else {
                        throw InstallError.extract(dependency: "wine", reason: L10n.string("Wine 无法运行，请检查系统许可或 Rosetta 2。原有运行时未替换。"))
                    }
                }.value
                #endif
            }

            if managedFrameworks {
                try Task.checkCancellation()
                let frameworksReady = ManagedWineBackend.resolveFrameworksPath(
                    in: depDir,
                    fileExists: { env.fileManager.fileExists(atPath: $0) },
                    listDir: { (try? env.fileManager.contentsOfDirectory(atPath: $0)) ?? [] }
                ) != nil
                guard frameworksReady else {
                    throw InstallError.extract(dependency: name, reason: L10n.string("Wine 共享框架包缺少必要的运行库文件，原有运行时未替换。"))
                }
            }

            if managedDXMT {
                try Task.checkCancellation()
                let dxmtReady = ManagedWineBackend.resolveDXMTPath(
                    in: depDir,
                    fileExists: { env.fileManager.fileExists(atPath: $0) },
                    listDir: { (try? env.fileManager.contentsOfDirectory(atPath: $0)) ?? [] }
                ) != nil
                guard dxmtReady else {
                    throw InstallError.extract(dependency: name, reason: L10n.string("DXMT 包缺少必要的图形库文件，原有运行时未替换。"))
                }
            }

            if stagedSwap {
                try Task.checkCancellation()
                let backup = depsRoot + "/.\(name)-previous-" + UUID().uuidString
                let existed = env.fileManager.fileExists(atPath: finalDir)
                if existed { try env.fileManager.moveItem(atPath: finalDir, toPath: backup) }
                do { try env.fileManager.moveItem(atPath: depDir, toPath: finalDir) }
                catch {
                    if existed { try env.fileManager.moveItem(atPath: backup, toPath: finalDir) }
                    throw error
                }
                if existed { try? env.fileManager.removeItem(atPath: backup) }
            }
            installed.append(name)
        }

        return installed
    }

    /// 选对应架构的构建。
    /// build 的键有三种写法：分架构（`x86_64` / `arm64`）、`universal`、单一键。
    /// 另需映射：`currentArch()` 返回 `x64`，manifest 里写的是 `x86_64`。
    /// 优先级：精确匹配 arch → `universal` → 所有 link 相同则任取 → 只有一个 build。
    public static func pickBuild(spec: DependencySpec, arch: String) -> DependencyBuild? {
        let builds = spec.builds

        // ① 精确匹配（含 x64 ↔ x86_64 映射）
        let candidates = [arch, arch == "x64" ? "x86_64" : arch, "x86_64", "x64"]
        for key in candidates {
            if let build = builds[key] { return build }
        }

        // ② universal（mkxpz 与 RTP 都用这个键）
        if let universal = builds["universal"] { return universal }

        // ③ 所有 link 相同 → 随便取
        if let first = builds.values.first {
            let allSame = builds.values.allSatisfy { $0.link == first.link }
            if allSame { return first }
        }

        return nil
    }

    /// 从 URL 取归档文件名（去掉 query）。
    public static func archiveName(from link: String) -> String {
        guard let url = URL(string: link) else { return "download.bin" }
        let last = url.lastPathComponent
        return last.isEmpty ? "download.bin" : last
    }

    /// 安全的进度回调：抛错不能打断安装（见 install 的注释）。
    private static func safeProgress(
        _ onProgress: (@Sendable (InstallProgress) -> Void)?, _ event: InstallProgress
    ) {
        guard let onProgress else { return }
        // 进度回调没有 throws 签名，这里只做转发，不把它的结果当成败判据。
        onProgress(event)
    }
}

// MARK: - 更新

/// 一次更新的结果。
public struct UpdateEngineResult: Sendable, Equatable {
    /// 被原样保留的多版本依赖名。
    public var kept: [String]
    /// 被重新下载安装的依赖名。
    public var installed: [String]

    public init(kept: [String], installed: [String]) {
        self.kept = kept
        self.installed = installed
    }
}

extension EngineInstaller {

    /// 更新一个引擎，保住多版本依赖。
    /// ① 旧 manifest 里的多版本依赖 rename 到 `.update-preserve/`（rename 而非拷贝：目录上百 MB）。
    /// ② 写新 manifest，再清空非多版本依赖的 deps 子目录后重装，否则新 manifest 配旧二进制。
    /// ③ 装完在 defer 里搬回，成功失败都搬，失败时用户的运行时不会留在暂存区。
    /// - Parameters:
    ///   - root: 引擎目录
    ///   - previousDependencies: 旧 manifest 的依赖表（用来找多版本依赖）
    ///   - newDependencies: 新 engine 定义的依赖表
    public static func update(
        root: String,
        previousDependencies: [(name: String, spec: DependencySpec)],
        newDependencies: [(name: String, spec: DependencySpec)],
        env: InstallEnvironment,
        arch: String,
        onProgress: (@Sendable (InstallProgress) -> Void)? = nil
    ) async throws -> UpdateEngineResult {
        let depsRoot = (root as NSString).appendingPathComponent("deps")
        // Wine 自身使用暂存、验证后替换；不能先清空仍可用的旧运行时。
        if (root as NSString).lastPathComponent == "wine" {
            let installed = try await install(root: root, dependencies: newDependencies,
                                              env: env, arch: arch, onProgress: onProgress)
            return UpdateEngineResult(kept: [], installed: installed)
        }
        let preserveRoot = (root as NSString).appendingPathComponent(".update-preserve")

        // ① 找出多版本依赖并搬走
        let multiVersionNames = previousDependencies
            .filter { DependencyPath.isMultiVersion($0.name) }
            .map(\.name)

        var moved: [(relative: String, from: String)] = []
        do {
            for name in multiVersionNames {
                let relative = try DependencyPath.safe(name)
                let source = (depsRoot as NSString).appendingPathComponent(relative)
                // 用户没装过这个版本：没什么可保留的
                guard env.fileManager.fileExists(atPath: source) else { continue }

                let destination = (preserveRoot as NSString).appendingPathComponent(relative)
                try env.fileManager.createDirectory(
                    atPath: (destination as NSString).deletingLastPathComponent,
                    withIntermediateDirectories: true)
                try env.fileManager.moveItem(atPath: source, toPath: destination)
                moved.append((relative, destination))
            }
        } catch {
            throw InstallError.extract(dependency: L10n.string("多版本保留"), reason: error.localizedDescription)
        }

        // 用 defer 保证失败也搬回，否则多版本运行时留在 `.update-preserve/` 等于全坏。
        defer {
            for item in moved {
                let target = (depsRoot as NSString).appendingPathComponent(item.relative)
                try? env.fileManager.removeItem(atPath: target)
                try? env.fileManager.createDirectory(
                    atPath: (target as NSString).deletingLastPathComponent,
                    withIntermediateDirectories: true)
                try? env.fileManager.moveItem(atPath: item.from, toPath: target)
            }
            try? env.fileManager.removeItem(atPath: preserveRoot)
        }

        // ③ 清空非多版本依赖的 deps 子目录，避免新 manifest 配旧二进制
        let wanted = newDependencies.filter { !DependencyPath.isMultiVersion($0.name) }
        for (name, _) in wanted {
            guard let relative = try? DependencyPath.safe(name) else { continue }
            let depDir = (depsRoot as NSString).appendingPathComponent(relative)
            if env.fileManager.fileExists(atPath: depDir) {
                try? env.fileManager.removeItem(atPath: depDir)
            }
        }

        // 装非多版本依赖
        let installed = try await install(
            root: root, dependencies: wanted, env: env, arch: arch, onProgress: onProgress)

        return UpdateEngineResult(
            kept: moved.map(\.relative), installed: installed)
    }

    /// 卸载引擎：删掉整个模块目录。目录不存在时静默成功（幂等）。
    /// 卸载不需要额外清理：用户装过的运行时随引擎一起删才是预期；更新相反，必须保住多版本。
    public static func uninstall(root: String, fileManager: FileManager = .default) {
        try? fileManager.removeItem(atPath: root)
    }
}
