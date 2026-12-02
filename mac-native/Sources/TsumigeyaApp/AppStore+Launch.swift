// 启动、停止、诊断与运行状态轮询；NW.js 版本切换建议与 Wine 环境配置也在这里。
//
// 拆分自 `AppStore.swift`（纯搬运，行为不变）：这一组都真的碰进程，
// 与游戏库读写、设置落盘不是一回事。
import Foundation
import TsumigeyaCore

@MainActor
extension AppStore {
    // MARK: - 启动 / 停止

    /// 启动一个游戏。
    ///
    /// ⚠️ 流程三步，顺序不能变（每一步都有实测依据）：
    ///   ① 读 manifest 补缺省值 + 展开 `<dataDir>` 占位符
    ///      **漏这一步 = mkxp-z 崩在 kernel32**（踩过的真 bug）
    ///   ② 修正 nwjs 版本号（不带 v → 带 v）
    ///   ③ 构造启动计划 → spawn
    func launch(game: GameRecord) {
        refreshRunning()
        guard runningGames[game.id] == nil, !stoppingGames.contains(game.id) else { return }
        lastLaunchFailure.removeValue(forKey: game.id)
        if game.gameEngine == "wine", installTasks["wine"] != nil {
            lastLaunchFailure[game.id] = L("Wine 正在安装，请等待安装结束后再启动。")
            return
        }

        // ⓪ 启动前诊断（可在设置里关掉）。
        //
        // ⚠️ 只在**存在阻断问题**时才拦：诊断是纯本地文件扫描，
        //    而 `LaunchPlanner` 下面还会再报一次失败 —— 不能拿诊断替代它，
        //    诊断要提供的是「为什么」，不是「能不能」。
        //    拦下的理由必须写给用户看，不能静默不启动。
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

        // ① 补缺省值 + 展开占位符（**顺序不能反**，见 GameArgs 的注释）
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
            arch: Arch.current().rawValue, gameID: game.wineEnvironmentIdentity
        )

        switch LaunchPlanner.plan(engine: game.gameEngine, context: ctx) {
        case .failure(let failure):
            lastLaunchFailure[game.id] = failure.message
        case .success(let plan):
            let outcome = Launcher.launch(plan)
            if outcome.ok, let pid = outcome.pid {
                runningGames[game.id] = pid
                // 记下「这次用哪个版本、什么时候起的」：进程若很快消失，
                // refreshRunning 据此给出换版本建议（见 NwjsVersionAdvisor）
                if game.gameEngine == "nwjs" || game.gameEngine == "tyrano" {
                    launchAttempts[game.id] = (
                        version: args["version"]?.stringValue, startedAt: Date())
                } else {
                    launchAttempts.removeValue(forKey: game.id)
                }
                nwjsSwitchSuggestions.removeValue(forKey: game.id)
                // ⚠️ **启动成功后开始轮询**（否则游戏关了界面还显示"运行中"）
                startRunningPoll()
            } else {
                lastLaunchFailure[game.id] = outcome.detail
            }
        }
    }

    /// 换一个 NW.js 版本并立刻重启这个游戏。
    ///
    /// 写回 `gameArgs.version` 再启动：用户选过的版本要留下来，下次直接用它
    /// （`NwjsVersion.resolve` 优先用磁盘上存在的那一个），而不是每次重新踩一遍。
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

    func configureWine(game: GameRecord) {        guard game.gameEngine == "wine", runningGames[game.id] == nil, self.game(id: game.id) == game else { return }
        if installTasks["wine"] != nil {
            lastLaunchFailure[game.id] = L("Wine 正在安装，请等待安装结束后再打开环境设置。")
            return
        }
        lastLaunchFailure.removeValue(forKey: game.id)
        let binary = WineRuntime.binary(dataDir)
        let prefix = WineRuntime.prefix(dataDir: dataDir, folder: DetectPath.gameDirForFiles(game.gamePath), gameID: game.wineEnvironmentIdentity)
        let locale = game.gameArgs?["locale"]?.stringValue ?? "zh_CN.UTF-8"
        let plan = LaunchPlan(binary: binary, args: ["winecfg"], cwd: DetectPath.gameDirForFiles(game.gamePath), engine: "wine",
                              environment: ["WINEPREFIX": prefix, "WINEDEBUG": "-all", "LANG": locale, "LC_ALL": locale, "WINEDLLOVERRIDES": "winemenubuilder.exe=d"])
        let outcome = Launcher.launch(plan)
        if outcome.ok, let pid = outcome.pid { runningGames[game.id] = pid; startRunningPoll() }
        else { lastLaunchFailure[game.id] = outcome.detail }
    }

    /// 只读检查游戏、引擎运行时和启动计划，不执行 mkxp-z 的准备写入。
    func diagnoseLaunch(game: GameRecord) -> LaunchDiagnosis {
        LaunchDiagnostics.inspect(
            game: game,
            dataDir: dataDir,
            arch: Arch.current().rawValue,
            runningPID: runningGames[game.id]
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
            } else {
                lastLaunchFailure[game.id] = String(format: L("停止失败：进程 %@ 没退出"), "\(pid)")
            }
        }
    }

    /// 把内存里的进程表与真实进程对上。
    ///
    /// ⚠️ 为什么需要：启动器可能被强杀、游戏可能自己崩。
    ///    内存表不刷新就会出现「显示在跑，其实早没了」——那正是 D50 要防的事。
    func refreshRunning() {
        let processes = RunningProcesses()
        var alive: [String: Int32] = [:]
        for (id, pid) in runningGames where processes.isAlive(pid: pid) {
            alive[id] = pid
        }
        if alive != runningGames {
            for id in runningGames.keys where alive[id] == nil {
                // 「刚起来就没了」= 这个运行时压根没跑起来，可以建议换版本。
                // ⚠️ 用启动时刻算存活时长，不是用「现在」——玩了几小时再关不算失败。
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
                if let game = game(id: id), game.gameEngine == "wine",
                   let code = WineRuntime.lastExit(dataDir: dataDir, folder: DetectPath.gameDirForFiles(game.gamePath), gameID: game.wineEnvironmentIdentity),
                   code != 0 && code != 143 {
                    lastLaunchFailure[id] = String(format: L("Windows 程序已退出（退出码 %@）。请检查启动文件、语言环境及游戏所需依赖。"), "\(code)")
                }
            }
            runningGames = alive
        }
    }

    /// 运行状态轮询任务。
    ///
    /// ⚠️ **实测到的 bug 就出在这里**：
    ///    「关掉游戏之后，为什么还是显示游戏运行中？」
    ///
    ///    根因：`refreshRunning()` **只被 `load()` 调用过一次**（启动时），
    ///    之后**没有任何定时刷新** —— 内存表永远停在你启动游戏那一刻。
    ///    游戏关了，表里那个 pid 还在，界面就一直显示「运行中」。
    ///
    ///    显式点「停止」时确实会清（`stop(game:)` 里有 `removeValue`），
    ///    但用户是**自己去窗口关游戏**的，那条路径不会经过我们。
    ///
    /// 做法：2 秒一次轮询。
    ///
    /// ⚠️ **为什么是 2 秒**：
    ///   · 1 秒：`kill(pid, 0)` 很便宜，但每秒重绘一次列表是浪费（尤其几十个游戏时）
    ///   · 3 秒以上：用户关了游戏会觉得「界面反应好慢」
    ///   · **而且只在有游戏运行时才轮询**（见下）—— 一个都没有时完全不跑
    ///
    /// ⚠️ **判据是 `kill(pid, 0)` 而不是「进程名匹配」**：
    ///    pid 会被系统复用，但 2 秒内复用到同一个 pid 的概率极低，
    ///    而且我们的 pid 是 `spawn` 直接拿到的（不是猜的）。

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

    /// 停止轮询。
    func stopRunningPoll() {
        runningPollTask?.cancel()
        runningPollTask = nil
    }

    /// app 重新获得焦点时的刷新（切回启动器那一刻）。
    ///
    /// ⚠️ 为什么单独一个入口：**用户刚关掉游戏、刚切回启动器**时，
    ///    那一刻界面必须是对的 —— 不能让他等下一轮 2 秒轮询。
    ///
    /// 这是「关掉游戏后还显示运行中」那个 bug 的**第二条修复**：
    ///   ① 2 秒轮询（覆盖「游戏在后台被关」）
    ///   ② 切回应用时立刻刷（覆盖「用户就在眼前看到它没更新」）
    func refreshRunningFromAppActivation() {
        refreshRunning()
        // 还有游戏在跑 → 确保轮询在跑（可能被上一次的全停逻辑结束了）
        if !runningGames.isEmpty {
            startRunningPoll()
        }
    }
}
