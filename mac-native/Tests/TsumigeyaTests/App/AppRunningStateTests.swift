import Darwin
import Foundation
import Testing
@testable import TsumigeyaApp
@testable import TsumigeyaCore

@MainActor
private func waitForState(
    timeout: Duration = .seconds(6), _ condition: () -> Bool
) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while !condition(), clock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
    }
    try #require(condition(), "等待实际进程或游戏库状态更新超时")
}

// 使用真实启动路径和本地 sleep 进程；不下载运行时，不读用户游戏库。
@MainActor
private final class RunningGameFixture {
    let directory: URL
    let store = AppStore()
    let game: GameRecord
    private var pid: Int32?

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-running-" + UUID().uuidString)
        game = GameRecord(
            id: "fixture", gameTitle: "进程验收", gamePath: directory.appendingPathComponent("game.exe").path,
            gameEngine: "kirikiri")
        do {
            let binary = URL(fileURLWithPath: BinaryPaths.depsDir(directory.path, "kirikiri", "krkrsdl2"))
            try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "#!/bin/sh\nexec /bin/sleep 30\n".write(to: binary, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
            try Data().write(to: URL(fileURLWithPath: game.gamePath))
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    func launch() async throws {
        await store.load(dataDirectory: directory.path)
        store.launch(game: game)
        pid = store.runningGames[game.id]
        let launchedPID = try #require(pid, "本地测试进程未启动：\(store.lastLaunchFailure)")
        try #require(RunningProcesses().isAlive(pid: launchedPID))
        #expect(store.lastLaunchFailure[game.id] == nil)
    }

    func exitGame() async throws {
        let currentPID = try #require(pid)
        try #require(kill(currentPID, SIGTERM) == 0)
        try await waitForState { !RunningProcesses().isAlive(pid: currentPID) }
        pid = nil
    }

    /// 一个「运行时缺失」的游戏：诊断会判成阻断，启动必须被拦。
    @MainActor
    private final class MissingRuntimeFixture {
        let directory: URL
        let store = AppStore()
        let game: GameRecord

        init() throws {
            directory = FileManager.default.temporaryDirectory
                .appendingPathComponent("tsmg-norun-" + UUID().uuidString)
            game = GameRecord(
                id: "fixture", gameTitle: "缺运行时",
                gamePath: directory.appendingPathComponent("game.exe").path,
                gameEngine: "kirikiri")
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try Data().write(to: URL(fileURLWithPath: game.gamePath))
            } catch {
                try? FileManager.default.removeItem(at: directory)
                throw error
            }
        }
    }

    func cleanup() {
        store.stopRunningPoll()
        if let pid, RunningProcesses().isAlive(pid: pid) { kill(pid, SIGKILL) }
        try? FileManager.default.removeItem(at: directory)
    }
}

@Suite("应用运行状态")
@MainActor
struct AppRunningStateTests {
    @Test("设置关掉启动前诊断时，诊断不拦启动")
    func disabledDiagnosisDoesNotBlock() async throws {
        let fixture = try MissingRuntimeFixture()
        defer { fixture.cleanup() }
        await fixture.store.load(dataDirectory: fixture.directory.path)
        fixture.store.setSetting(.diagnoseBeforeLaunch, .bool(false))

        fixture.store.launch(game: fixture.game)
        // 关掉诊断后仍然走到启动计划，由它自己报「运行时不存在」——
        // 报错来源必须是 Planner，不能是诊断。
        let failure = try #require(fixture.store.lastLaunchFailure[fixture.game.id])
        #expect(failure.contains("运行时不存在"), "实际：\(failure)")
    }

    @Test("开启启动前诊断时，阻断问题会拦下启动并说明原因")
    func enabledDiagnosisBlocksLaunch() async throws {
        let fixture = try MissingRuntimeFixture()
        defer { fixture.cleanup() }
        await fixture.store.load(dataDirectory: fixture.directory.path)
        fixture.store.setSetting(.diagnoseBeforeLaunch, .bool(true))

        // 前置：这个游戏确实被诊断判成有阻断问题
        try #require(fixture.store.diagnoseLaunch(game: fixture.game).hasBlockingIssues)

        fixture.store.launch(game: fixture.game)
        #expect(fixture.store.runningGames[fixture.game.id] == nil)
        let failure = try #require(fixture.store.lastLaunchFailure[fixture.game.id])
        #expect(failure.contains("启动前检查发现阻断问题"), "实际：\(failure)")
    }

    @Test("正常启动后，游戏自行退出无需手工刷新即可从运行表消失")
    func launchStartsAutomaticRefresh() async throws {        let fixture = try RunningGameFixture()
        defer { fixture.cleanup() }
        try await fixture.launch()
        try await fixture.exitGame()
        try await waitForState { fixture.store.runningGames[fixture.game.id] == nil }
    }

    @Test("切回应用立即清除已退出游戏，不依赖后台轮询")
    func activationRefreshesImmediately() async throws {
        let fixture = try RunningGameFixture()
        defer { fixture.cleanup() }
        try await fixture.launch()
        fixture.store.stopRunningPoll()
        try await fixture.exitGame()
        try #require(fixture.store.runningGames[fixture.game.id] != nil)
        fixture.store.refreshRunningFromAppActivation()
        #expect(fixture.store.runningGames[fixture.game.id] == nil)
    }

    @Test("切回应用保留存活游戏，并恢复之后的自动刷新")
    func activationRestartsPollingForLiveGame() async throws {
        let fixture = try RunningGameFixture()
        defer { fixture.cleanup() }
        try await fixture.launch()
        fixture.store.stopRunningPoll()
        fixture.store.refreshRunningFromAppActivation()
        #expect(fixture.store.runningGames[fixture.game.id] != nil)
        try await fixture.exitGame()
        try await waitForState { fixture.store.runningGames[fixture.game.id] == nil }
    }
    @Test("Wine 安装期间拒绝启动、环境设置与卸载")
    func wineInstallProtectsRuntime() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("wine-install-guard-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let game = GameRecord(id: "1", gameTitle: "测试", gamePath: directory.appendingPathComponent("Game.exe").path, gameEngine: "wine")
        let map = GameMap(games: [game.id: game])
        try JSONStore.defaultEncoder.encode(map).write(to: directory.appendingPathComponent("games.json"))
        let store = AppStore()
        await store.load(dataDirectory: directory.path)
        store.installTasks["wine"] = Task { }
        defer { store.installTasks.removeValue(forKey: "wine"); store.stopRunningPoll() }
        let module = URL(fileURLWithPath: BinaryPaths.moduleDir(directory.path, "wine"))
        try FileManager.default.createDirectory(at: module, withIntermediateDirectories: true)
        store.launch(game: game)
        #expect(store.runningGames.isEmpty)
        #expect(store.lastLaunchFailure[game.id]?.contains("正在安装") == true)
        store.configureWine(game: game)
        #expect(store.runningGames.isEmpty)
        #expect(store.lastLaunchFailure[game.id]?.contains("再打开环境设置") == true)
        store.uninstallEngine("wine")
        #expect(store.engineErrors["wine"]?.contains("等待安装结束") == true)
        #expect(FileManager.default.fileExists(atPath: module.path))
    }

}

/// 一个「运行时缺失」的游戏：诊断会判成阻断，用来验证启动前诊断的接线。
///
/// 只建目录与占位文件，**不装任何运行时** —— 所以 `LaunchDiagnostics`
/// 必然给出 `engineBinaryMissing` 这条阻断项。
@MainActor
private final class MissingRuntimeFixture {
    let directory: URL
    let store = AppStore()
    let game: GameRecord

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-norun-" + UUID().uuidString)
        game = GameRecord(
            id: "fixture", gameTitle: "缺运行时",
            gamePath: directory.appendingPathComponent("game.exe").path,
            gameEngine: "kirikiri")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data().write(to: URL(fileURLWithPath: game.gamePath))
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    func cleanup() {
        store.stopRunningPoll()
        try? FileManager.default.removeItem(at: directory)
    }
}
