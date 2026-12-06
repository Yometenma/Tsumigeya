// 启动、停止、诊断与运行状态轮询；NW.js 版本切换建议与 Wine 环境配置也在这里。
// 这一组都真的碰进程，与游戏库读写、设置落盘不是一回事。
import Foundation
#if canImport(AppKit)
import AppKit
#endif
import TsumigeyaCore

@MainActor
extension AppStore {
    // MARK: - 启动 / 停止

    /// 启动一个游戏。
    ///
    /// 流程三步，顺序不能变：① 读 manifest 补缺省值 + 展开 `<dataDir>` 占位符（漏了会让 mkxp-z 崩在
    /// kernel32）；② 修正 nwjs 版本号（不带 v → 带 v）；③ 构造启动计划 → spawn。
    func launch(game: GameRecord) {
        refreshRunning()
        guard runningGames[game.id] == nil, !stoppingGames.contains(game.id) else { return }
        lastLaunchFailure.removeValue(forKey: game.id)
        if game.gameEngine == "wine",
           effectiveWineBackendKind(for: game) == .managed,
           installTasks["wine"] != nil {
            lastLaunchFailure[game.id] = L("Wine 正在安装，请等待安装结束后再启动。")
            return
        }
        if game.gameEngine == "wine", isWineContainerBusy(gameID: game.id) {
            lastLaunchFailure[game.id] = L("Windows 容器正在执行维护操作，请等待完成后再启动。")
            return
        }

        // 启动前诊断（可在设置里关闭）；仅在存在阻断问题时拦截并提示原因。
        if settingBool(.diagnoseBeforeLaunch) {
            let diagnosis = diagnoseLaunch(game: game)
            if diagnosis.hasBlockingIssues {
                let blocking = diagnosis.items
                    .filter { $0.level == .blocking }
                    .map(\.title)
                    .joined(separator: "；")
                lastLaunchFailure[game.id] = String(
                    format: L("启动前检查发现阻断问题：%@\n打开「检查启动条件」查看详情。"),
                    blocking)
                return
            }
        }

        // ① 补缺省值 + 展开占位符（顺序不能反，见 `GameArgs` 的注释）。
        var args = GameArgs.prepare(
            userArgs: game.gameArgs, dataDir: dataDir, engine: game.gameEngine)

        // ② 修正 nwjs 版本
        if game.gameEngine == "nwjs" || game.gameEngine == "tyrano" {
            if let resolved = NwjsVersion.resolve(
                dataDir: dataDir, current: args["version"]?.stringValue) {
                args["version"] = .string(resolved)
            }
        }

        // ③ 构造计划
        let ctx = LaunchContext(
            folder: DetectPath.gameDirForFiles(game.gamePath),
            gamePath: game.gamePath,
            gameArgs: args,
            gameTitle: game.gameTitle,
            dataDir: dataDir,
            arch: Arch.current().rawValue,
            gameID: game.wineEnvironmentIdentity,
            wineBackendConfiguration: wineBackendConfiguration
        )

        switch LaunchPlanner.plan(engine: game.gameEngine, context: ctx) {
        case .failure(let failure):
            lastLaunchFailure[game.id] = failure.message
        case .success(let plan):
            let outcome = Launcher.launch(plan)
            if outcome.ok, let pid = outcome.pid {
                runningGames[game.id] = pid
                playSessionStarts[game.id] = Date()
                if game.gameEngine == "wine" {
                    let backendID = effectiveWineBackendKind(for: game).rawValue
                    let prefix = WineRuntime.prefix(
                        dataDir: dataDir,
                        folder: DetectPath.gameDirForFiles(game.gamePath),
                        gameID: game.wineEnvironmentIdentity,
                        backendID: backendID
                    )
                    if let currentPhase = WineRuntime.phase(
                        dataDir: dataDir,
                        folder: DetectPath.gameDirForFiles(game.gamePath),
                        gameID: game.wineEnvironmentIdentity,
                        backendID: backendID
                    ) {
                        wineLaunchPhases[game.id] = currentPhase
                    } else if !FileManager.default.fileExists(atPath: prefix + "/system.reg") {
                        wineLaunchPhases[game.id] = .initializing
                    } else {
                        wineLaunchPhases[game.id] = .running
                    }
                } else {
                    wineLaunchPhases.removeValue(forKey: game.id)
                }
                // 记下这次用的版本与启动时间：进程若很快消失，`refreshRunning` 据此给出换版本建议。
                if game.gameEngine == "nwjs" || game.gameEngine == "tyrano" {
                    launchAttempts[game.id] = (
                        version: args["version"]?.stringValue, startedAt: Date())
                } else {
                    launchAttempts.removeValue(forKey: game.id)
                }
                nwjsSwitchSuggestions.removeValue(forKey: game.id)
                // 启动成功后开始轮询，否则游戏关了界面还显示运行中。
                startRunningPoll()
            } else {
                lastLaunchFailure[game.id] = outcome.detail
            }
        }
    }

    /// 换一个 NW.js 版本并立刻重启这个游戏。
    ///
    /// 写回 `gameArgs.version` 再启动：用户选过的版本要留下来，下次直接用它。
    func relaunchWithNwjsVersion(gameID: String, version: String) {
        guard let game = game(id: gameID) else { return }
        guard runningGames[gameID] == nil else { return }
        var args = game.gameArgs ?? [:]
        args["version"] = .string(version)
        guard updateGame(
            id: game.id, title: game.gameTitle, engine: game.gameEngine, gameArgs: args)
        else { return }
        nwjsSwitchSuggestions.removeValue(forKey: gameID)
        if let updated = self.game(id: gameID) { launch(game: updated) }
    }

    func configureWine(game: GameRecord) {
        guard game.gameEngine == "wine", !isWineContainerBusy(gameID: game.id), self.game(id: game.id) == game else { return }
        let backend = wineBackend(for: game)
        if backend.kind == .managed, installTasks["wine"] != nil {
            lastLaunchFailure[game.id] = L("Wine 正在安装，请等待安装结束后再打开环境设置。")
            return
        }
        lastLaunchFailure.removeValue(forKey: game.id)
        let binary = backend.wineBinaryPath
        let folder = DetectPath.gameDirForFiles(game.gamePath)
        let prefix = winePrefixPath(for: game)
        let options = (try? WineRuntime.parseOptions(from: game.gameArgs ?? [:]).get()) ?? WineLaunchOptions()
        let plan = LaunchPlan(binary: binary, args: ["winecfg"], cwd: folder, engine: "wine",
                              environment: backend.environment(prefix: prefix, options: options))
        let outcome = Launcher.launch(plan)
        if outcome.ok, let pid = outcome.pid {
            runningGames[game.id] = pid
            wineLaunchPhases[game.id] = FileManager.default.fileExists(atPath: prefix + "/system.reg") ? .running : .initializing
            startRunningPoll()
        } else { lastLaunchFailure[game.id] = outcome.detail }
    }

    func revealWineLastLaunchLog(for game: GameRecord) {
        guard game.gameEngine == "wine" else { return }
        let path = WineRuntime.lastLaunchLogPath(
            dataDir: dataDir,
            folder: DetectPath.gameDirForFiles(game.gamePath),
            gameID: game.wineEnvironmentIdentity,
            backendID: effectiveWineBackendKind(for: game).rawValue
        )
        guard FileManager.default.fileExists(atPath: path) else {
            showToast(L("尚未生成启动日志，请先启动一次游戏。"), systemImage: "doc.text")
            return
        }
        #if canImport(AppKit)
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        #endif
    }

    /// 只读检查游戏、引擎运行时和启动计划，不执行 mkxp-z 的准备写入。
    func diagnoseLaunch(game: GameRecord) -> LaunchDiagnosis {
        LaunchDiagnostics.inspect(
            game: game,
            dataDir: dataDir,
            arch: Arch.current().rawValue,
            runningPID: runningGames[game.id],
            wineBackendConfiguration: wineBackendConfiguration
        )
    }

    /// 等待进程退出会耗时数秒，不能占住界面线程。
    func stop(game: GameRecord) {
        guard let pid = runningGames[game.id], !stoppingGames.contains(game.id) else { return }
        stoppingGames.insert(game.id)
        Task {
            let stopped = await Task.detached {
                RunningProcesses().terminate(pid: pid)
            }.value
            stoppingGames.remove(game.id)
            guard runningGames[game.id] == pid else { return }
            if stopped {
                runningGames.removeValue(forKey: game.id)
                wineLaunchPhases.removeValue(forKey: game.id)
                finishPlaySession(gameID: game.id)
            } else {
                lastLaunchFailure[game.id] = String(format: L("停止失败：进程 %@ 没退出"), "\(pid)")
            }
        }
    }

    /// 把内存里的进程表与真实进程对上。启动器可能被强杀、游戏可能自己崩，内存表不刷新就会出现
    /// 「显示在跑，其实早没了」。
    func refreshRunning() {
        let processes = RunningProcesses()
        var alive: [String: Int32] = [:]
        for (id, pid) in runningGames where processes.isAlive(pid: pid) {
            alive[id] = pid
        }
        var updatedPhases: [String: WineLaunchPhase] = [:]
        for id in alive.keys {
            if let game = game(id: id), game.gameEngine == "wine" {
                if let phase = WineRuntime.phase(
                    dataDir: dataDir,
                    folder: DetectPath.gameDirForFiles(game.gamePath),
                    gameID: game.wineEnvironmentIdentity,
                    backendID: effectiveWineBackendKind(for: game).rawValue
                ) {
                    updatedPhases[id] = phase
                } else if let existing = wineLaunchPhases[id] {
                    updatedPhases[id] = existing
                }
            }
        }
        if updatedPhases != wineLaunchPhases {
            wineLaunchPhases = updatedPhases
        }
        if alive != runningGames {
            for id in runningGames.keys where alive[id] == nil {
                wineLaunchPhases.removeValue(forKey: id)
                finishPlaySession(gameID: id)
                // 「刚起来就没了」= 这个运行时压根没跑起来，可以建议换版本。存活时长用启动时刻算，
                // 不是用「现在」：玩了几小时再关不算失败。
                if let attempt = launchAttempts.removeValue(forKey: id) {
                    let elapsed = Date().timeIntervalSince(attempt.startedAt)
                    let installed = NwjsVersion.availableVersions(dataDir: dataDir)
                    if let game = game(id: id),
                       let suggestion = NwjsVersionAdvisor.suggestion(
                           engine: game.gameEngine, installed: installed,
                           current: attempt.version, exitedAfter: elapsed) {
                        nwjsSwitchSuggestions[id] = suggestion
                    } else {
                        nwjsSwitchSuggestions.removeValue(forKey: id)
                    }
                }
                if let game = game(id: id), game.gameEngine == "wine" {
                    refreshWineContainerInfo(for: game)
                    if let code = WineRuntime.lastExit(
                        dataDir: dataDir,
                        folder: DetectPath.gameDirForFiles(game.gamePath),
                        gameID: game.wineEnvironmentIdentity,
                        backendID: effectiveWineBackendKind(for: game).rawValue
                    ),
                       code != 0 && code != 143 {
                        lastLaunchFailure[id] = String(format: L("Windows 程序已退出（退出码 %@）。请检查启动文件、语言环境或查看最近启动日志排查原因。"), "\(code)")
                    }
                }
            }
            runningGames = alive
        }
    }

    /// 2 秒轮询运行中的进程存活状态（仅在有游戏运行时启动）。
    func startRunningPoll() {
        runningPollTask?.cancel()
        runningPollTask = nil

        runningPollTask = Task { [weak self] in
            while !Task.isCancelled {
                // 2 秒一次
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { return }
                guard let self else { return }

                let stillRunning = await MainActor.run { () -> Bool in
                    self.refreshRunning()
                    return !self.runningGames.isEmpty
                }

                // 全停 → 结束轮询（下次启动游戏会重新起）
                if !stillRunning {
                    await MainActor.run { self.runningPollTask = nil }
                    return
                }
            }
        }
    }

    /// 结束一次游玩会话并原子更新 `play-stats.json`；游戏已移除或数据目录变化时不写回。
    func finishPlaySession(gameID: String, endedAt: Date = Date()) {
        guard let startedAt = playSessionStarts.removeValue(forKey: gameID) else { return }
        guard game(id: gameID) != nil, !dataDir.isEmpty else { return }
        let directory = dataDir
        let result = PlayStatsStore.recordSession(
            dataDir: directory, gameID: gameID, startedAt: startedAt, endedAt: endedAt)
        if case .success(let updated) = result {
            playStats[gameID] = updated
        }
    }

    /// 停止轮询。
    func stopRunningPoll() {
        runningPollTask?.cancel()
        runningPollTask = nil
    }

    /// app 重新获得焦点时的刷新：用户刚关掉游戏、刚切回启动器的那一刻界面必须是对的，不能等下一轮轮询。
    /// 它与 2 秒轮询一起覆盖两种处境：游戏在后台被关，以及用户就看着它没更新。
    func refreshRunningFromAppActivation() {
        refreshRunning()
        // 还有游戏在跑 → 确保轮询在跑（可能被上一次的全停逻辑结束了）
        if !runningGames.isEmpty {
            startRunningPoll()
        }
    }
}
