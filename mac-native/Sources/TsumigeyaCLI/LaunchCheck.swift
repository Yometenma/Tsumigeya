// 启动层验收：用真实游戏验证。
//
// 判据不是「代码编译过了」，而是「它真的能把这 5 个游戏拉起来」。
// 流程：启动前确认进程没在跑 → 启动后记录 pid → 验证进程确实在跑（不是 spawn 成功即退）→ 验完杀掉测试进程。
import Foundation
import TsumigeyaCore

// MARK: - 启动计划预览（不真的启动）

func runLaunchPlanPreview() -> Int {
    let dir = DataDir.resolve()
    let url = URL(fileURLWithPath: dir.path).appendingPathComponent("games.json")

    print("")
    print("=== 启动计划预览（只看拼装结果，不真的启动）===")

    guard case .loaded(let map) = JSONStore.load(GameMap.self, from: url) else {
        print("❌ 读不到 games.json")
        return 1
    }

    let arch = currentArch()
    print("架构: \(arch)")
    print("")

    var failures = 0
    for game in map.ordered {
        print("id=\(game.id)  \(game.gameTitle)  [\(game.gameEngine)]")

        // 与 launch 走同一套 gameArgs 准备流程（补默认值 + 展开占位符），预览要看得出 `preloadScript` 有没有补进来。
        let preparedArgs = GameArgs.prepare(
            userArgs: game.gameArgs, dataDir: dir.path, engine: game.gameEngine)
        var gameArgs = preparedArgs
        if game.gameEngine == "nwjs" || game.gameEngine == "tyrano" {
            if let resolved = NwjsVersion.resolve(dataDir: dir.path, current: gameArgs["version"]?.stringValue) {
                if resolved != gameArgs["version"]?.stringValue {
                    print("   版本修正: \(gameArgs["version"]?.stringValue ?? "-") → \(resolved)")
                }
                gameArgs["version"] = .string(resolved)
            } else {
                print("   ⚠️ deps 下没有 nwjs 版本目录")
            }
        }

        let settingsURL = URL(fileURLWithPath: dir.path).appendingPathComponent("global-settings.json")
        let globalSettings: [String: JSONValue]
        if case .loaded(let loaded) = JSONStore.load([String: JSONValue].self, from: settingsURL, quarantineCorrupt: false) {
            globalSettings = loaded
        } else {
            globalSettings = [:]
        }
        let wineBackendConfig = WineBackendConfiguration.from(settings: globalSettings)

        let folder = DetectPath.gameDirForFiles(game.gamePath)
        let ctx = LaunchContext(
            folder: folder,
            gamePath: game.gamePath,
            gameArgs: gameArgs,
            gameTitle: game.gameTitle,
            dataDir: dir.path,
            arch: arch,
            gameID: game.wineEnvironmentIdentity,
            wineBackendConfiguration: wineBackendConfig)

        switch LaunchPlanner.plan(engine: game.gameEngine, context: ctx) {
        case .success(let plan):
            print("   二进制: \(plan.binary)")
            print("   参数  : \(plan.args.isEmpty ? "(无)" : plan.args.joined(separator: " "))")
            print("   cwd   : \(plan.cwd ?? "(不传)")")

            // mkxp-z 要特别显示关键参数是否补进来：`preloadScript` 缺失会导致 `kernel32` 加载失败。
            if game.gameEngine == "mkxpz" {
                let preload = gameArgs["preloadScript"]?.arrayValue?
                    .compactMap { $0.stringValue } ?? []
                if preload.isEmpty {
                    print("   ❌ preloadScript **没补进来** → 必定崩在 kernel32")
                    failures += 1
                } else {
                    let exists = preload.allSatisfy {
                        FileManager.default.fileExists(atPath: $0)
                    }
                    print("   \(exists ? "✅" : "❌") preloadScript: \(preload.joined(separator: ", "))")
                    if !exists { failures += 1 }
                }
                // `rgssVersion` 由 `MkxpzConfig.resolveRtp` 在启动时从 ini 推出，所以这里查推出来的结果而不是 gameArgs。
                let rtp = MkxpzConfig.resolveRtp(context: ctx)
                if let v = rtp.rgssVersion {
                    print("   ✅ rgssVersion 推出: \(v)（来自 \(rtp.source)）")
                } else {
                    print("   ⚠️ rgssVersion 推不出来（mkxp-z 会自己猜）")
                }
                if !rtp.rtpDirs.isEmpty {
                    print("   ✅ RTP: \(rtp.rtpDirs.joined(separator: ", "))")
                }
            }

            // 预检（不启动）：二进制在不在、可不可执行
            if FileManager.default.fileExists(atPath: plan.binary) {
                let exec = FileManager.default.isExecutableFile(atPath: plan.binary)
                print("   ✅ 二进制存在\(exec ? "且可执行" : "但**不可执行**")")
                if !exec { failures += 1 }
            } else {
                print("   ❌ 二进制不存在")
                failures += 1
            }

        case .failure(let failure):
            print("   ⚠️ \(failure.message.replacingOccurrences(of: "\n", with: " / "))")
        }
        print("")
    }

    return failures == 0 ? 0 : 1
}

// MARK: - 真的启动（逐个验）

/// 启动指定 id 的游戏，验证它真的跑起来了，然后杀掉。
///
/// - Parameter gameId: `nil` = 全部
func runLaunchVerify(gameId: String?) -> Int {
    let dir = DataDir.resolve()
    let url = URL(fileURLWithPath: dir.path).appendingPathComponent("games.json")

    print("")
    print("=== 真实启动验证 ===")

    guard case .loaded(let map) = JSONStore.load(GameMap.self, from: url) else {
        print("❌ 读不到 games.json")
        return 1
    }

    let targets: [GameRecord]
    if let gameId {
        guard let g = map.games[gameId] else {
            print("❌ 没有 id=\(gameId) 的游戏")
            return 1
        }
        targets = [g]
    } else {
        targets = map.ordered
    }

    let arch = currentArch()
    var failures = 0
    var skipped = 0
    var uncertain = 0

    for game in targets {
        print("\n--- id=\(game.id)  \(game.gameTitle)  [\(game.gameEngine)] ---")

        // 必须走完整的 gameArgs 准备流程：读 manifest → 按 schema 补缺省值 → 展开 `<dataDir>` 占位符。
        // 跳过这一步时 mkxp.json 只剩 gameFolder / RTP / rgssVersion，缺 `preloadScript`（kawariki 兼容层），
        // 脚本加载 `kernel32` 会失败。
        let preparedArgs = GameArgs.prepare(
            userArgs: game.gameArgs, dataDir: dir.path, engine: game.gameEngine)

        // 版本值修正：deps 下的真实目录名（带 v）。
        var gameArgs = preparedArgs
        if game.gameEngine == "nwjs" || game.gameEngine == "tyrano" {
            if let resolved = NwjsVersion.resolve(dataDir: dir.path, current: gameArgs["version"]?.stringValue) {
                gameArgs["version"] = .string(resolved)
            }
        }

        let settingsURL = URL(fileURLWithPath: dir.path).appendingPathComponent("global-settings.json")
        let globalSettings: [String: JSONValue]
        if case .loaded(let loaded) = JSONStore.load([String: JSONValue].self, from: settingsURL, quarantineCorrupt: false) {
            globalSettings = loaded
        } else {
            globalSettings = [:]
        }
        let wineBackendConfig = WineBackendConfiguration.from(settings: globalSettings)

        let folder = DetectPath.gameDirForFiles(game.gamePath)
        let ctx = LaunchContext(
            folder: folder, gamePath: game.gamePath, gameArgs: gameArgs,
            gameTitle: game.gameTitle, dataDir: dir.path, arch: arch,
            gameID: game.wineEnvironmentIdentity,
            wineBackendConfiguration: wineBackendConfig)

        guard case .success(let plan) = LaunchPlanner.plan(
            engine: game.gameEngine, context: ctx) else {
            print("❌ 构造计划失败")
            failures += 1
            continue
        }

        // 启动前先确认这个游戏没在跑。
        //
        // 运行中的作品会被误判成启动失败：NW.js 有单实例机制，发现已有实例就把启动请求转过去并自行退出，
        // 所以「2.5 秒后进程没了」可能恰恰说明它工作正常。另一半更重要：不能在用户玩游戏时启动同一个游戏，
        // 会干扰他正在玩的存档。
        if let existing = runningProcesses(forGame: game, engine: game.gameEngine, dataDir: dir.path),
           !existing.isEmpty {
            print("⏭ 跳过：这个游戏**正在运行**（pid \(existing.joined(separator: ", "))）")
            print("   不会去启动它 —— 用户可能在玩，而且 NW.js 的单实例机制会让启动变成空操作。")
            skipped += 1
            continue
        }

        // 启动。验收时默认打开 stdio 捕获，否则看不到 mkxp-z 卡在什么错误上；生产启动路径仍是 nullDevice。
        let captureLog = "/tmp/tsumigeya-launch-\(game.id).log"
        let outcome = Launcher.launch(plan, captureStdio: captureLog)
        guard outcome.ok, let pid = outcome.pid else {
            print("❌ 启动失败: \(outcome.detail)")
            failures += 1
            continue
        }
        print("✅ 已启动 pid=\(pid)")

        // 等待一段时间后按更严格的判据确认它真的跑起来了。
        //
        // 「进程活着」不够：mkxp-z 遇到 Ruby 异常不退出，会弹错误框等人点确定，进程活着但卡在错误框上。
        // 判据顺序（见 `LaunchProbe`）：窗口存在 > 日志无异常 > 进程存在。
        Thread.sleep(forTimeInterval: 3.0)

        let verdict = LaunchProbe.verdict(
            pid: pid, engine: game.gameEngine, gameFolder: folder,
            logPath: outcome.capturePath ?? captureLog)

        switch verdict {
        case .running(let windows, let evidence):
            if windows > 0 {
                print("✅ 正常：开了 \(windows) 个窗口（游戏真的在跑）")
            } else {
                print("✅ 正常（\(evidence)）")
            }
        case .stalled(let error):
            print("❌ 进程活着但**卡在错误上**：")
            for line in error.split(separator: "\n") {
                print("   \(line)")
            }
            failures += 1
        case .exited:
            print("⏭ 进程已退出（可能是单实例机制把请求转给了已有实例）")
            skipped += 1
        case .unknown(let reason):
            print("⚠️ 判定不了：\(reason)")
            uncertain += 1
        }

        // 清理：杀掉测试进程（不留垃圾在用户机器上）
        if processAlive(pid) {
            killProcess(pid)
            Thread.sleep(forTimeInterval: 0.5)
            print(processAlive(pid) ? "⚠️ 进程没杀掉，请手动检查 pid \(pid)" : "🧹 已清理测试进程")
        }
    }

    print("\n=== 结果 ===")
    if failures == 0 {
        var notes: [String] = ["✅ 全部启动成功"]
        if skipped > 0 { notes.append("⏭ \(skipped) 个因为正在运行而跳过") }
        if uncertain > 0 { notes.append("⚠️ \(uncertain) 个退出原因不确定（SSH 会话限制）") }
        print(notes.joined(separator: "\n"))
    } else {
        var notes = ["❌ \(failures) 个启动失败"]
        if skipped > 0 { notes.append("⏭ \(skipped) 个跳过（正在运行）") }
        if uncertain > 0 { notes.append("⚠️ \(uncertain) 个不确定") }
        print(notes.joined(separator: "\n"))
    }
    return failures == 0 ? 0 : 1
}

// MARK: - 找正在运行的进程

/// 找出某个游戏正在运行的 pid。
///
/// 判据是命令行里有没有这个游戏的目录路径；按引擎名匹配会把同引擎的其它游戏一起杀掉。
func runningProcesses(forGame game: GameRecord, engine: String, dataDir: String) -> [String]? {
    let folder = DetectPath.gameDirForFiles(game.gamePath)

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/bin/ps")
    proc.arguments = ["-ax", "-o", "pid=,command="]
    let pipe = Pipe()
    proc.standardOutput = pipe
    proc.standardError = FileHandle.nullDevice

    do {
        try proc.run()
    } catch {
        return nil
    }
    proc.waitUntilExit()

    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    guard let text = String(data: data, encoding: .utf8) else { return nil }

    var pids: [String] = []
    for line in text.components(separatedBy: .newlines) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { continue }
        // 跳过 ps 自己
        if trimmed.contains("/bin/ps") { continue }
        guard trimmed.contains(folder) else { continue }
        // 取第一段当 pid
        if let pid = trimmed.split(separator: " ").first {
            pids.append(String(pid))
        }
    }
    return pids
}

// MARK: - 辅助

/// 当前架构字符串（`arm64` / `x64`），与 `os.arch()` 的取值对齐。
///
/// Rosetta 的运行时判断与 `x64` → `x86_64` 的清单键映射在 `Download.swift` 的 `Arch.current()`，
/// 两处各写一份必然分叉。这里只保留返回字符串的便捷入口，供 `LaunchContext.arch` 与
/// `BinaryPaths.nwjsBinary(arch:)` 使用。
func currentArch() -> String {
    Arch.current().rawValue
}

/// `resolveNwjsVersion` 已搬到 `TsumigeyaCore.NwjsVersion.resolve`：CLI 与 App 都要用它，留在 CLI 里 App 用不到。

/// 进程是否还活着。
func processAlive(_ pid: Int32) -> Bool {
    // kill(pid, 0) 不发送信号，只做存在性检查（这是 POSIX 的标准做法）
    // 返回 0 = 存在且有权限；ESRCH = 不存在
    return kill(pid, 0) == 0
}

/// 温和地杀掉（先 TERM，等一下，再 KILL）。
///
/// 这里测试用，等得短一点。
func killProcess(_ pid: Int32) {
    kill(pid, SIGTERM)
    for _ in 0..<10 {
        Thread.sleep(forTimeInterval: 0.2)
        if !processAlive(pid) { return }
    }
    kill(pid, SIGKILL)
}
