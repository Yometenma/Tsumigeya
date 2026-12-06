// Wine 容器生命周期管理与常见运行库补齐（全部磁盘扫描与安装均在后台执行）。
import Foundation
#if canImport(AppKit)
import AppKit
#endif
import TsumigeyaCore

@MainActor
extension AppStore {
    func winePrefixPath(for game: GameRecord) -> String {
        WineRuntime.prefix(
            dataDir: dataDir,
            folder: DetectPath.gameDirForFiles(game.gamePath),
            gameID: game.wineEnvironmentIdentity
        )
    }

    func isWineContainerBusy(gameID: String) -> Bool {
        runningGames[gameID] != nil
            || wineRuntimeProgress[gameID] != nil
            || wineResettingGames.contains(gameID)
    }

    /// 异步计算容器磁盘占用与已安装运行库状态，带 token 防止旧任务回写已删除或重载状态。
    func refreshWineContainerInfo(for game: GameRecord) {
        guard game.gameEngine == "wine", !dataDir.isEmpty else { return }
        guard self.game(id: game.id) == game else { return }

        winePrefixSizeTasks.removeValue(forKey: game.id)?.task.cancel()
        let token = UUID()
        let expectedDataDir = dataDir
        let prefix = winePrefixPath(for: game)
        winePrefixSizeLoading.insert(game.id)

        let task = Task { [weak self] in
            let snapshot: (size: Int64, runtimes: Set<WineRuntimePackageID>) = await Task.detached(priority: .utility) {
                let bytes = WinePrefixManager.diskUsage(prefix: prefix, cancelled: { Task.isCancelled })
                let installed = Set(WineRuntimePackages.installedRecords(prefix: prefix).keys)
                return (bytes, installed)
            }.value

            guard !Task.isCancelled, let self else { return }
            guard self.dataDir == expectedDataDir,
                  self.game(id: game.id) == game,
                  self.winePrefixSizeTasks[game.id]?.token == token else { return }

            self.winePrefixSizeTasks.removeValue(forKey: game.id)
            self.winePrefixSizeLoading.remove(game.id)
            self.winePrefixSizes[game.id] = snapshot.size
            self.wineInstalledRuntimes[game.id] = snapshot.runtimes
        }
        winePrefixSizeTasks[game.id] = (token, task)
    }

    func openWineDriveC(for game: GameRecord) {
        guard game.gameEngine == "wine" else { return }
        let prefix = winePrefixPath(for: game)
        let driveC = WinePrefixManager.driveCPath(for: prefix)
        guard WinePrefixManager.isInitialized(prefix: prefix) else {
            showToast(L("容器尚未初始化，请先启动一次游戏。"), systemImage: "folder")
            return
        }
        #if canImport(AppKit)
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: driveC)
        #endif
    }

    /// 在当前游戏的 Wine 容器内运行补丁、汉化包或 DLC 安装程序（不计入游玩时长）。
    func runExecutableInWinePrefix(game: GameRecord, executablePath: String) {
        refreshRunning()
        guard game.gameEngine == "wine",
              !isWineContainerBusy(gameID: game.id),
              self.game(id: game.id) == game else { return }
        if installTasks["wine"] != nil {
            lastLaunchFailure[game.id] = L("Wine 正在安装，请等待安装结束后再运行容器内程序。")
            return
        }
        lastLaunchFailure.removeValue(forKey: game.id)

        let folder = DetectPath.gameDirForFiles(game.gamePath)
        let planResult = WinePrefixManager.planAuxiliaryExecutable(
            executablePath: executablePath,
            dataDir: dataDir,
            folder: folder,
            gameID: game.wineEnvironmentIdentity,
            gameArgs: game.gameArgs ?? [:]
        )

        switch planResult {
        case .failure(let failure):
            lastLaunchFailure[game.id] = failure.message
        case .success(let plan):
            let outcome = Launcher.launch(plan)
            if outcome.ok, let pid = outcome.pid {
                runningGames[game.id] = pid
                let prefix = winePrefixPath(for: game)
                wineLaunchPhases[game.id] = FileManager.default.fileExists(atPath: prefix + "/system.reg")
                    ? .running : .initializing
                startRunningPoll()
            } else {
                lastLaunchFailure[game.id] = outcome.detail
            }
        }
    }

    func repairWineFonts(for game: GameRecord) {
        guard game.gameEngine == "wine", !isWineContainerBusy(gameID: game.id) else { return }
        let prefix = winePrefixPath(for: game)
        do {
            try FileManager.default.createDirectory(
                atPath: (prefix as NSString).deletingLastPathComponent,
                withIntermediateDirectories: true
            )
            try WineRuntime.repairFonts(prefix: prefix)
            showToast(L("已排定中日文字体修复，下次启动游戏时自动生效。"))
        } catch {
            operationError = String(format: L("重修字体映射失败：%@"), error.localizedDescription)
        }
    }

    func resetWinePrefix(for game: GameRecord) {
        refreshRunning()
        guard game.gameEngine == "wine",
              !isWineContainerBusy(gameID: game.id),
              self.game(id: game.id) == game else { return }

        let expectedDataDir = dataDir
        let prefix = winePrefixPath(for: game)
        winePrefixSizeTasks.removeValue(forKey: game.id)?.task.cancel()
        winePrefixSizeLoading.remove(game.id)
        wineResettingGames.insert(game.id)
        wineRuntimeErrors.removeValue(forKey: game.id)

        Task { [weak self] in
            let removalError: String? = await Task.detached(priority: .userInitiated) {
                do {
                    try WinePrefixManager.removePrefix(at: prefix, dataDir: expectedDataDir)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value

            guard let self else { return }
            self.wineResettingGames.remove(game.id)
            guard self.dataDir == expectedDataDir, self.game(id: game.id) == game else { return }
            if let removalError {
                self.operationError = String(format: L("重置容器失败：%@"), removalError)
            } else {
                self.winePrefixSizes[game.id] = 0
                self.wineInstalledRuntimes[game.id] = []
                self.lastLaunchFailure.removeValue(forKey: game.id)
                self.showToast(L("已重置 Windows 容器。"))
            }
        }
    }

    func installWineRuntimePackage(_ packageID: WineRuntimePackageID, for game: GameRecord) {
        refreshRunning()
        guard game.gameEngine == "wine",
              !isWineContainerBusy(gameID: game.id),
              self.game(id: game.id) == game else { return }
        if installTasks["wine"] != nil {
            wineRuntimeErrors[game.id] = L("Wine 正在安装，请等待安装结束后再补齐运行库。")
            return
        }

        let expectedDataDir = dataDir
        let folder = DetectPath.gameDirForFiles(game.gamePath)
        let gameID = game.id
        let envID = game.wineEnvironmentIdentity
        let gameArgs = game.gameArgs ?? [:]
        let pkg = WineRuntimePackages.package(for: packageID)
        let token = UUID()

        wineRuntimeErrors.removeValue(forKey: gameID)
        wineRuntimeProgress[gameID] = WineRuntimeInstallProgress(
            packageID: packageID,
            stepIndex: 0,
            stepCount: pkg.assets.count,
            assetName: pkg.assets.first?.filename ?? pkg.displayName,
            stage: .verifying
        )

        let task = Task { [weak self] in
            do {
                try await WineRuntimePackages.install(
                    packageID: packageID,
                    dataDir: expectedDataDir,
                    folder: folder,
                    gameID: envID,
                    gameArgs: gameArgs,
                    onProgress: { [weak self] progress in
                        Task { @MainActor in
                            guard let self,
                                  self.dataDir == expectedDataDir,
                                  self.wineRuntimeInstallTasks[gameID]?.token == token else { return }
                            self.wineRuntimeProgress[gameID] = progress
                        }
                    }
                )

                guard let self,
                      self.dataDir == expectedDataDir,
                      self.wineRuntimeInstallTasks[gameID]?.token == token else { return }
                self.wineRuntimeInstallTasks.removeValue(forKey: gameID)
                self.wineRuntimeProgress.removeValue(forKey: gameID)
                if let current = self.game(id: gameID) {
                    self.refreshWineContainerInfo(for: current)
                }
                self.showToast(String(format: L("已完成补齐：%@"), pkg.displayName))
            } catch WineRuntimeInstallError.cancelled {
                guard let self, self.wineRuntimeInstallTasks[gameID]?.token == token else { return }
                self.wineRuntimeInstallTasks.removeValue(forKey: gameID)
                self.wineRuntimeProgress.removeValue(forKey: gameID)
                self.showToast(L("已取消运行库补齐。"), systemImage: "xmark.circle")
            } catch is CancellationError {
                guard let self, self.wineRuntimeInstallTasks[gameID]?.token == token else { return }
                self.wineRuntimeInstallTasks.removeValue(forKey: gameID)
                self.wineRuntimeProgress.removeValue(forKey: gameID)
            } catch {
                guard let self,
                      self.dataDir == expectedDataDir,
                      self.wineRuntimeInstallTasks[gameID]?.token == token else { return }
                self.wineRuntimeInstallTasks.removeValue(forKey: gameID)
                self.wineRuntimeProgress.removeValue(forKey: gameID)
                self.wineRuntimeErrors[gameID] = error.localizedDescription
                if let current = self.game(id: gameID) {
                    self.refreshWineContainerInfo(for: current)
                }
            }
        }
        wineRuntimeInstallTasks[gameID] = (token, task)
    }

    func cancelWineRuntimeInstall(gameID: String) {
        wineRuntimeInstallTasks.removeValue(forKey: gameID)?.task.cancel()
        wineRuntimeProgress.removeValue(forKey: gameID)
    }
}
