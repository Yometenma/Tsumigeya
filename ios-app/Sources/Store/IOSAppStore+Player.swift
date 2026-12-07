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
}
