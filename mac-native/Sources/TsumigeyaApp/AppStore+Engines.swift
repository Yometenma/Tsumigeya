import Foundation
import AppKit
import TsumigeyaCore

@MainActor
extension AppStore {

    // MARK: - 安装进度状态

    /// 一次安装的进度状态。与 core 的 `InstallProgress` 不同：那个是事件流（step / download），这里是归约好的「一句话 + 一个数值」。
    enum EngineProgress: Sendable {
        /// 某阶段进行中（无法预知时长）→ 不确定进度条
        case step(label: String)
        /// 下载中。`total` 可能为 nil：服务器不给 content-length。
        case downloading(name: String, received: Int64, total: Int64?)
    }

    // MARK: - 运行时是否就绪

    /// 引擎运行时是否已装。判据是「二进制能找到」而不是「目录存在」：下载中断会留下缺二进制的目录。
    func isEngineInstalled(_ folder: String) -> Bool {
        installedEngines.contains(effectiveRuntimeFolder(for: folder))
    }

    /// 实际需要下载/安装的运行时目录（如 TyranoScript 复用 NW.js）。
    func effectiveRuntimeFolder(for engineFolder: String) -> String {
        guard let def = EngineRegistry.find(folder: engineFolder),
              let reused = EngineStatus.reusesRuntime(of: def) else {
            return engineFolder
        }
        return reused
    }

    /// 统计库中使用指定引擎的游戏数量。
    func gameCount(usingEngine engineFolder: String) -> Int {
        games.filter { $0.gameEngine == engineFolder }.count
    }

    /// 某运行时目录是否正被运行中的游戏占用（含 Tyrano 复用 nwjs）。
    /// 查不到游戏记录的运行中进程保守视为占用，避免误删。
    func isRuntimeInUse(_ runtimeFolder: String) -> Bool {
        let target = effectiveRuntimeFolder(for: runtimeFolder)
        for runningID in runningGames.keys {
            guard let runningGame = game(id: runningID) else { return true }
            if effectiveRuntimeFolder(for: runningGame.gameEngine) == target {
                return true
            }
        }
        return false
    }

    /// 统计库中可启动但运行时尚未安装的游戏数量（用于侧栏「引擎管理」角标）。
    var missingRuntimeGameCount: Int {
        games.filter { game in
            guard let def = EngineRegistry.find(folder: game.gameEngine), def.launchable else { return false }
            return !isEngineInstalled(game.gameEngine)
        }.count
    }

    /// 重新扫描已装引擎（打开引擎页 / 添加向导时调）。
    func refreshInstalledEngines() {
        var set: Set<String> = []
        for engine in EngineRegistry.launchable {
            var version = ""
            if engine.folder == "nwjs" {
                version = NwjsVersion.resolve(dataDir: dataDir, current: nil) ?? ""
            }
            if BinaryPaths.binary(
                for: engine.folder, dataDir: dataDir,
                version: version, arch: Arch.current().rawValue) != nil {
                set.insert(engine.folder)
            }
        }
        installedEngines = set
    }

    // MARK: - 引擎参数 schema

    /// 读某个引擎的 manifest（带缓存）。编辑页参数表单每次重绘都要 schema，逐次读盘会让输入变卡。
    func manifest(for engine: String) -> Manifest? {
        if let cached = manifestCache[engine] { return cached }
        guard let loaded = ManifestStore.load(dataDir: dataDir, engine: engine) else {
            return nil
        }
        manifestCache[engine] = loaded
        return loaded
    }

    /// `multi-version` 参数的可选值（扫磁盘上真实存在的版本目录）。当前只有 nwjs 的 `version` 是这种类型，
    /// 其余引擎传空数组即可，`EngineArgs.control` 会回落成不可选并提示。
    func availableVersions(for def: GameArgDef, engine: String) -> [String] {
        guard def.type == "multi-version", engine == "nwjs" else { return [] }
        return NwjsVersion.availableVersions(dataDir: dataDir)
    }

    // MARK: - 引擎状态与安装

    /// 刷新引擎状态表。
    func refreshEngineEntries() {
        engineEntries = EngineStatus.scan(dataDir: dataDir)
        installedEngines = Set(engineEntries.filter(\.installed).map(\.id))
    }

    /// 安装一个引擎。
    ///
    /// - Parameters:
    ///   - folder: 引擎 folder
    ///   - force: `true` = 已装也重装（覆盖）
    ///
    /// 非 force 时拒绝覆盖已装的，与 CLI 同一保护：用户机器上可能已有 1.1GB 运行时。
    func installEngine(_ folder: String, force: Bool) {
        guard let definition = EngineRegistry.find(folder: folder) else { return }

        // 已经在装 → 忽略重复点击
        if installTasks[folder] != nil { return }

        // 已装且非 force → 拒绝
        let root = BinaryPaths.moduleDir(dataDir, folder)
        refreshEngineEntries()
        if !force && installedEngines.contains(folder) {
            engineErrors[folder] = String(format: L("「%@」已经装了。要重装请点「重装」。"), "\(definition.name)")
            return
        }
        if isRuntimeInUse(folder) {
            engineErrors[folder] = L("请先停止正在使用此引擎的游戏，再安装或重新安装运行时。")
            return
        }
        var acceptRosettaLicense = false
        if folder == "wine", Arch.current().rawValue == "arm64", !WineRuntime.rosettaAvailable() {
            let alert = NSAlert()
            alert.messageText = L("安装 Wine 所需的 Rosetta 2？")
            alert.informativeText = L("此 Wine 运行时需要 Rosetta 2。继续即表示同意 Apple 的 Rosetta 2 软件许可，启动器将调用系统安装程序。取消不会安装。")
            alert.addButton(withTitle: L("同意并安装"))
            alert.addButton(withTitle: L("取消"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            acceptRosettaLicense = true
        }
        engineErrors.removeValue(forKey: folder)
        let token = UUID()
        installTokens[folder] = token

        let deps = EngineDependencies.dependencies(for: folder)
        engineProgress[folder] = .step(label: L("准备中"))

        let task = Task { [weak self] in
            guard let self else { return }
            await self.runInstall(folder: folder, root: root, deps: deps, token: token, acceptRosettaLicense: acceptRosettaLicense)
        }
        installTasks[folder] = task
    }

    /// 真正的安装执行。
    ///
    /// 整个流程在 `Task` 里跑：RTP 有 244MB，阻塞主线程会冻住 UI，用户会以为卡死然后强杀。
    private func runInstall(
        folder: String, root: String, deps: [(name: String, spec: DependencySpec)], token: UUID, acceptRosettaLicense: Bool
    ) async {
        defer {
            if installTokens[folder] == token {
                engineProgress.removeValue(forKey: folder)
                installTasks.removeValue(forKey: folder)
                installTokens.removeValue(forKey: folder)
                refreshEngineEntries()
            }
        }
        let downloader = Downloader()
        let env = InstallEnvironment(
            download: { url, destination, progress in
                try await downloader.download(url, to: destination) { p in
                    progress?(p.receivedBytes, p.totalBytes)
                }
                let attrs = try? FileManager.default.attributesOfItem(atPath: destination)
                return (attrs?[.size] as? Int64) ?? 0
            },
            extract: { archive, destination in
                try Task.checkCancellation()
                try Extract.extractArchive(archive: archive, to: destination)
                try Task.checkCancellation()
            }
        )

        do {
            // 先写 manifest（全新安装时本地还没有）。
            try FileManager.default.createDirectory(
                atPath: root, withIntermediateDirectories: true)
            let manifestJSON = JSONValue.object(
                EngineDependencies.buildManifest(for: EngineRegistry.find(folder: folder)!))
            let data = try JSONStore.defaultEncoder.encode(manifestJSON)
            let path = (root as NSString).appendingPathComponent("manifest.json")
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            try Task.checkCancellation()

            _ = try await EngineInstaller.install(
                root: root,
                dependencies: deps,
                env: env,
                arch: Arch.current().rawValue,
                acceptRosettaLicense: acceptRosettaLicense,
                onProgress: { [weak self] event in
                    // 进度回调在后台线程 → 必须切回 MainActor 才能改已发布状态。
                    Task { @MainActor in
                        guard let self, self.installTokens[folder] == token,
                              self.installTasks[folder]?.isCancelled == false else { return }
                        switch event {
                        case .step(let key, let label, _):
                            let human = Self.humanLabel(forKey: key, label: label)
                            self.engineProgress[folder] = .step(label: human)
                        case .download(let name, let received, let total):
                            self.engineProgress[folder] = .downloading(
                                name: name, received: received, total: total)
                        }
                    }
                })

        } catch {
            if !Task.isCancelled {
                let message = (error as? InstallError)?.message ?? error.localizedDescription
                engineErrors[folder] = String(format: L("安装失败：%@"), "\(message)")
            }
        }
    }

    /// 追加安装一个 NW.js 版本（多版本共存）。与 `installEngine("nwjs")` 的区别：这里装的是用户挑的那一个，
    /// 装完不动其它已装版本。
    func installNwjsVersion(_ version: String) {
        let folder = "nwjs"
        guard installTasks[folder] == nil else {
            engineErrors[folder] = L("正在安装，请等这次结束。")
            return
        }
        guard let dependency = EngineDependencies.nwjsDependency(forVersion: version) else {
            engineErrors[folder] = String(format: L("不认识的 NW.js 版本：%@"), "\(version)")
            return
        }
        if NwjsVersion.availableVersions(dataDir: dataDir).contains(version) {
            engineErrors[folder] = String(format: L("「%@」已经装了。"), "\(version)")
            return
        }
        if isRuntimeInUse(folder) {
            engineErrors[folder] = L("请先停止正在使用 NW.js 的游戏，再安装运行时。")
            return
        }
        engineErrors.removeValue(forKey: folder)
        let token = UUID()
        installTokens[folder] = token
        let root = BinaryPaths.moduleDir(dataDir, folder)
        engineProgress[folder] = .step(label: L("准备中"))

        let task = Task { [weak self] in
            guard let self else { return }
            // 复用 runInstall：进度、取消、错误处理与「安装引擎」完全一致。
            // 复用 runInstall：进度、取消、错误处理与「安装引擎」一致。它会重写 manifest.json 且不含追加的版本，
            // 但版本枚举靠扫 `deps/version/` 目录，不依赖 manifest。
            await self.runInstall(
                folder: folder, root: root, deps: [dependency], token: token,
                acceptRosettaLicense: false)
        }
        installTasks[folder] = task
    }

    /// 把进度事件的 i18n key 翻成人话。
    ///
    /// core 只给 key（如 `progress.download`），文案在 App 的 `.lproj` 表里。
    private static func humanLabel(forKey key: String, label: String) -> String {
        switch key {
        case "progress.prepare": return String(format: L("准备 %@"), "\(label)")
        case "progress.download": return String(format: L("正在下载 %@"), "\(label)")
        case "progress.extracting": return String(format: L("正在解压 %@"), "\(label)")
        case "progress.done": return String(format: L("%@ 完成"), "\(label)")
        default: return label
        }
    }

    /// 取消安装。
    ///
    /// 语义是「丢弃这次任务」而不是优雅回滚：已下载的部分会留下半截目录，`EngineStatus.scan` 按
    /// 「二进制能否找到」判定，会显示成未装、可重装覆盖。不做自动清理。
    func cancelEngineInstall(_ folder: String) {
        guard let task = installTasks[folder] else { return }
        task.cancel()
        engineProgress[folder] = .step(label: L("正在取消…"))
    }

    /// 卸载引擎（删掉整个模块目录）。
    func uninstallEngine(_ folder: String) {
        refreshRunning()
        guard !isRuntimeInUse(folder), installTasks[folder] == nil else {
            engineErrors[folder] = L("请先停止正在使用此引擎的游戏并等待安装结束，再卸载运行时。")
            return
        }
        let root = BinaryPaths.moduleDir(dataDir, folder)
        EngineInstaller.uninstall(root: root)
        refreshEngineEntries()
    }
}
