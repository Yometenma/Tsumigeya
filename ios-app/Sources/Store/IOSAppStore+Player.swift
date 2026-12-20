import Foundation
import TsumigeyaCore

extension IOSAppStore {

    func launchGame(_ game: GameRecord) async {
        let mode = playMode(for: game)
        guard mode.isLaunchable else {
            if case .unavailable(let reason) = mode {
                errorBanner = reason
            }
            return
        }

        if case .easyRPGWasm = mode, !isEasyRPGInstalled {
            errorBanner = L("请先在「运行库」页面下载 EasyRPG WebAssembly 运行时后再启动 RPG Maker 2000/2003 游戏。")
            return
        }

        if case .renPyWasm = mode, !isRenPyWebInstalled {
            errorBanner = L("请先在「运行库」页面下载 Ren'Py WebAssembly 运行时后再启动桌面原包 Ren'Py 游戏。")
            return
        }

        if case .godotWasm(_, let pack) = mode, !isGodotWebInstalled(pack.runtimeSlot) {
            errorBanner = L("请先在「运行库」页面下载 %@ 运行时后再启动此 Godot 游戏。", pack.runtimeSlot.displayName)
            return
        }

        if case .ruffleWasm = mode, !isRuffleWebInstalled {
            errorBanner = L("请先在「运行库」页面下载 Ruffle Flash 运行时后再启动此 .swf 作品。")
            return
        }

        activeSession = ActivePlaySession(game: game, mode: mode, startedAt: Date())
    }

    func finishActiveSession() async {
        guard let session = activeSession else { return }
        activeSession = nil
        guard !dataDir.isEmpty else { return }
        _ = PlayStatsStore.recordSession(
            dataDir: dataDir,
            gameID: session.game.id,
            startedAt: session.startedAt,
            endedAt: Date())
        await reloadLibrary()
    }

    func downloadEasyRPGRuntime() async {
        guard !dataDir.isEmpty, !isDownloadingEasyRPG else { return }
        isDownloadingEasyRPG = true
        easyRPGDownloadProgress = 0
        errorBanner = nil
        defer { isDownloadingEasyRPG = false }

        do {
            try await EasyRPGWebRuntimeManager.shared.install(dataDir: dataDir) { progress in
                Task { @MainActor [weak self] in
                    self?.easyRPGDownloadProgress = progress
                }
            }
            await refreshRuntimeStatuses()
            statusBanner = L("EasyRPG WebAssembly 运行时已安装就绪。")
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    func removeEasyRPGRuntime() async {
        guard !dataDir.isEmpty else { return }
        do {
            try await EasyRPGWebRuntimeManager.shared.remove(dataDir: dataDir)
            await refreshRuntimeStatuses()
            statusBanner = L("已清理 EasyRPG 运行时缓存。")
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    func downloadRenPyWebRuntime() async {
        guard !dataDir.isEmpty, !isDownloadingRenPyWeb else { return }
        isDownloadingRenPyWeb = true
        renPyWebDownloadProgress = 0
        errorBanner = nil
        defer { isDownloadingRenPyWeb = false }

        do {
            try await RenPyWebRuntimeManager.shared.install(dataDir: dataDir) { progress in
                Task { @MainActor [weak self] in
                    self?.renPyWebDownloadProgress = progress
                }
            }
            await refreshRuntimeStatuses()
            statusBanner = L("Ren'Py WebAssembly 运行时已安装就绪。")
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    func removeRenPyWebRuntime() async {
        guard !dataDir.isEmpty else { return }
        do {
            try await RenPyWebRuntimeManager.shared.remove(dataDir: dataDir)
            await refreshRuntimeStatuses()
            statusBanner = L("已清理 Ren'Py 运行时缓存。")
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    func downloadGodotWebRuntime(_ slot: GodotWebRuntimeSlot) async {
        guard !dataDir.isEmpty, downloadingGodotWebSlot == nil else { return }
        downloadingGodotWebSlot = slot
        godotWebDownloadProgress = 0
        errorBanner = nil
        defer { downloadingGodotWebSlot = nil }

        do {
            try await GodotWebRuntimeManager.shared.install(slot: slot, dataDir: dataDir) { progress in
                Task { @MainActor [weak self] in
                    self?.godotWebDownloadProgress = progress
                }
            }
            await refreshRuntimeStatuses()
            statusBanner = L("%@ 运行时已安装就绪。", slot.displayName)
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    func removeGodotWebRuntime(_ slot: GodotWebRuntimeSlot) async {
        guard !dataDir.isEmpty else { return }
        do {
            try await GodotWebRuntimeManager.shared.remove(slot: slot, dataDir: dataDir)
            await refreshRuntimeStatuses()
            statusBanner = L("已清理 %@ 运行时缓存。", slot.displayName)
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    func downloadRuffleWebRuntime() async {
        guard !dataDir.isEmpty, !isDownloadingRuffleWeb else { return }
        isDownloadingRuffleWeb = true
        ruffleWebDownloadProgress = 0
        errorBanner = nil
        defer { isDownloadingRuffleWeb = false }

        do {
            try await RuffleWebRuntimeManager.shared.install(dataDir: dataDir) { progress in
                Task { @MainActor [weak self] in
                    self?.ruffleWebDownloadProgress = progress
                }
            }
            await refreshRuntimeStatuses()
            statusBanner = L("Ruffle Flash 运行时已安装就绪。")
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    func removeRuffleWebRuntime() async {
        guard !dataDir.isEmpty else { return }
        do {
            try await RuffleWebRuntimeManager.shared.remove(dataDir: dataDir)
            await refreshRuntimeStatuses()
            statusBanner = L("已清理 Ruffle Flash 运行时缓存。")
        } catch {
            errorBanner = error.localizedDescription
        }
    }
}
