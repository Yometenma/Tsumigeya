import Foundation
import os
import Testing
@testable import TsumigeyaCore

func wineTestPE() -> Data {
    var data = Data(repeating: 0, count: 68)
    data[0] = 0x4d; data[1] = 0x5a; data[60] = 64
    data.replaceSubrange(64..<68, with: [0x50, 0x45, 0, 0])
    return data
}

@Suite("Wine 安装、识别与启动")
struct WineRuntimeTests {
    func fixture() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("wine-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("只用真实 PE 兜底，专用运行时优先；选中的 EXE 不丢失")
    func detection() throws {
        let folder = try fixture(); defer { try? FileManager.default.removeItem(at: folder) }
        let exe = folder.appendingPathComponent("实际入口.EXE")
        try wineTestPE().write(to: exe)
        #expect(EngineRegistry.detect(exe: exe.path)?.folder == "wine")
        #expect(GameImport.inspect(selectedPath: exe.path).entryPath == exe.path)
        try Data("not an exe".utf8).write(to: folder.appendingPathComponent("fake.exe"))
        #expect(EngineRegistry.detect(exe: folder.appendingPathComponent("fake.exe").path) == nil)
        try Data().write(to: folder.appendingPathComponent("nw.dll"))
        try Data().write(to: folder.appendingPathComponent("package.json"))
        #expect(EngineRegistry.detect(exe: exe.path)?.folder == "nwjs")
        #expect(EngineRegistry.all.allSatisfy { $0.launchable })
        #expect(!EngineRegistry.all.contains { ["unity", "rpgbakin", "wolfrpg"].contains($0.folder) })
    }

    @Test("选择普通文件也能识别 Wine；唯一入口自动填写，多个入口不猜选")
    func importingOrdinaryFile() throws {
        let folder = try fixture(); defer { try? FileManager.default.removeItem(at: folder) }
        let readme = folder.appendingPathComponent("说明.txt")
        let exe = folder.appendingPathComponent("启动.exe")
        try Data("说明".utf8).write(to: readme)
        #expect(GameImport.inspect(selectedPath: readme.path).engine == nil)
        try wineTestPE().write(to: exe)
        let single = GameImport.inspect(selectedPath: readme.path)
        #expect(single.engine?.folder == "wine")
        #expect(single.resolvedFolder == folder.path)
        #expect(single.entryPath == exe.path)
        try wineTestPE().write(to: folder.appendingPathComponent("配置.exe"))
        let multiple = GameImport.inspect(selectedPath: readme.path)
        #expect(multiple.engine?.folder == "wine")
        #expect(multiple.entryPath.isEmpty)
        #expect(GameImport.inspect(selectedPath: exe.path).entryPath == exe.path)
        try Data().write(to: folder.appendingPathComponent("nw.dll"))
        try Data().write(to: folder.appendingPathComponent("package.json"))
        #expect(GameImport.inspect(selectedPath: readme.path).engine?.folder == "nwjs")
    }

    @Test("多个入口拒绝猜测，明确指定时使用参数数组和正确工作目录")
    func plans() throws {
        let folder = try fixture(); defer { try? FileManager.default.removeItem(at: folder) }
        let a = folder.appendingPathComponent("游戏 ' A.exe")
        let b = folder.appendingPathComponent("uninstall.exe")
        try wineTestPE().write(to: a); try wineTestPE().write(to: b)
        let context = LaunchContext(folder: folder.path, gamePath: folder.appendingPathComponent("missing.exe").path,
                                    gameArgs: [:], gameTitle: "测试", dataDir: folder.path, arch: "x64", gameID: "game:7")
        #expect(throws: (any Error).self) { try WineRuntime.plan(context, fileExists: { _ in true }, listDir: { _ in [a.lastPathComponent, b.lastPathComponent] }).get() }
        let selected = LaunchContext(folder: folder.path, gamePath: a.path,
            gameArgs: ["arguments": .array([.string("a b"), .string("$(touch nope)")]), "locale": .string("ja_JP.UTF-8")],
            gameTitle: "测试", dataDir: folder.path, arch: "x64", gameID: "game:7")
        let plan = try WineRuntime.plan(selected, fileExists: { _ in true }, listDir: { _ in [] }).get()
        #expect(plan.args == [a.path, "a b", "$(touch nope)"])
        #expect(plan.cwd == folder.path)
        #expect(plan.environment["LANG"] == "ja_JP.UTF-8")
        #expect(plan.environment["WINEPREFIX"] == WineRuntime.prefix(dataDir: folder.path, folder: folder.path, gameID: "game:7"))
        #expect(try LaunchPlanner.plan(engine: "wolfrpg", context: selected, fileExists: { _ in true }, listDir: { _ in [] }).get().engine == "wine")
    }

    @Test("旧标识读取为 Wine，原始键和未知字段写回保留")
    func migration() throws {
        for engine in ["unity", "rpgbakin", "wolfrpg"] {
            let object: [String: JSONValue] = ["gameTitle": .string("测试"), "gameEngine": .string(engine), "gamePath": .string("/games/a/Actual.exe"), "custom": .object(["x": .int(1)])]
            let data = try JSONStore.defaultEncoder.encode(JSONValue.object(object))
            var game = try JSONDecoder().decode(GameRecord.self, from: data)
            #expect(game.gameEngine == "wine")
            #expect(EngineRegistry.find(folder: engine)?.folder == "wine")
            let encoded = try JSONDecoder().decode(JSONValue.self, from: JSONStore.defaultEncoder.encode(game))
            #expect(encoded.objectValue?["gameEngine"]?.stringValue == engine)
            #expect(encoded.objectValue?["custom"] == object["custom"])
            let identity = game.wineEnvironmentIdentity
            game.gameTitle = "改标题"
            game.gameEngine = "wine"
            #expect(game.wineEnvironmentIdentity == identity)
            game.gamePath = "/moved/Actual.exe"
            #expect(game.wineEnvironmentIdentity == identity)
        }
    }

    @Test("新记录独立环境不因游戏编号复用而串用；环境不随运行时卸载")
    func environments() {
        let a = GameRecord(id: "", gameTitle: "A", gamePath: "/game/A.exe", gameEngine: "wine")
        let b = GameRecord(id: "", gameTitle: "A", gamePath: "/game/A.exe", gameEngine: "wine")
        #expect(a.wineEnvironmentIdentity != b.wineEnvironmentIdentity)
        let prefix = WineRuntime.prefix(dataDir: "/data", folder: "/game", gameID: a.wineEnvironmentIdentity)
        #expect(!prefix.contains("/modules/"))
        #expect(prefix == WineRuntime.prefix(dataDir: "/data", folder: "/moved", gameID: a.wineEnvironmentIdentity))
    }

    @Test("安装定义包含校验且 manifest 往返保留校验和中文参数")
    func manifest() throws {
        let definition = try #require(EngineRegistry.find(folder: "wine"))
        let object = EngineDependencies.buildManifest(for: definition)
        let manifest = try JSONDecoder().decode(Manifest.self, from: JSONStore.defaultEncoder.encode(JSONValue.object(object)))
        #expect(manifest.dependencies["wine"]?.builds["universal"]?.sha256?.count == 64)
        #expect(manifest.dependencies["frameworks"]?.builds["universal"]?.sha256?.count == 64)
        #expect(manifest.dependencies["dxmt"]?.builds["universal"]?.sha256?.count == 64)
        #expect(Set(manifest.gameArgs.keys) == [
            "wineBackend", "executable", "arguments", "locale", "graphicsBackend",
            "retinaMode", "virtualDesktop", "windowsVersion", "bepInExCompat",
            "syncMode", "forceD3D11", "dllOverrides", "customEnvironment", "debugLog",
        ])
        #expect(ManifestStore.load(dataDir: "/missing", engine: "wine")?.gameArgs.count == 14)
    }

    @Test("后端环境变量：DXMT / WineD3D、msync / esync / off、默认日文与调试日志")
    func backendAndOptions() throws {
        let folder = try fixture(); defer { try? FileManager.default.removeItem(at: folder) }
        let exe = folder.appendingPathComponent("Game.exe")
        try wineTestPE().write(to: exe)
        let wineBin = folder.appendingPathComponent("modules/wine/deps/wine/wswine.bundle/bin/wine")
        let wineServer = folder.appendingPathComponent("modules/wine/deps/wine/wswine.bundle/bin/wineserver")
        let wineLib = folder.appendingPathComponent("modules/wine/deps/wine/wswine.bundle/lib/wine")
        let dxmtRoot = folder.appendingPathComponent("modules/wine/deps/dxmt/dxmt-v0.80")
        try FileManager.default.createDirectory(at: wineBin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wineLib, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dxmtRoot.appendingPathComponent("x86_64-unix"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dxmtRoot.appendingPathComponent("x86_64-windows"), withIntermediateDirectories: true)
        try Data().write(to: wineBin)
        try Data().write(to: wineServer)
        try Data().write(to: dxmtRoot.appendingPathComponent("x86_64-unix/winemetal.so"))
        try Data().write(to: dxmtRoot.appendingPathComponent("x86_64-windows/d3d11.dll"))
        try Data().write(to: dxmtRoot.appendingPathComponent("x86_64-windows/dxgi.dll"))

        let base = LaunchContext(folder: folder.path, gamePath: exe.path, gameArgs: [:],
                                 gameTitle: "测试", dataDir: folder.path, arch: "arm64", gameID: "game:1")
        let defaultPlan = try WineRuntime.plan(base, fileExists: { FileManager.default.fileExists(atPath: $0) },
                                               listDir: { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }).get()
        #expect(defaultPlan.binary == wineBin.path)
        #expect(defaultPlan.environment["LANG"] == "ja_JP.UTF-8")
        #expect(defaultPlan.environment["WINEDEBUG"] == "err+all,fixme-all")
        #expect(defaultPlan.environment["WINEMSYNC"] == "1")
        #expect(defaultPlan.environment["WINEESYNC"] == nil)
        #expect(defaultPlan.environment["WINEDLLPATH"] == "\(dxmtRoot.path):\(wineLib.path)")

        let wined3dCtx = LaunchContext(folder: folder.path, gamePath: exe.path,
            gameArgs: ["graphicsBackend": .string("wined3d"), "syncMode": .string("esync"),
                       "locale": .string("zh_CN.UTF-8"), "debugLog": .bool(true)],
            gameTitle: "测试", dataDir: folder.path, arch: "arm64", gameID: "game:1")
        let wined3dPlan = try WineRuntime.plan(wined3dCtx, fileExists: { FileManager.default.fileExists(atPath: $0) },
                                               listDir: { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }).get()
        #expect(wined3dPlan.environment["WINEDLLPATH"] == nil)
        #expect(wined3dPlan.environment["WINEMSYNC"] == nil)
        #expect(wined3dPlan.environment["WINEESYNC"] == "1")
        #expect(wined3dPlan.environment["LANG"] == "zh_CN.UTF-8")
        #expect(wined3dPlan.environment["WINEDEBUG"] == "warn+all,err+all")

        let offCtx = LaunchContext(folder: folder.path, gamePath: exe.path,
            gameArgs: ["syncMode": .string("off")],
            gameTitle: "测试", dataDir: folder.path, arch: "arm64", gameID: "game:1")
        let offPlan = try WineRuntime.plan(offCtx, fileExists: { FileManager.default.fileExists(atPath: $0) },
                                           listDir: { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }).get()
        #expect(offPlan.environment["WINEMSYNC"] == nil)
        #expect(offPlan.environment["WINEESYNC"] == nil)
    }

    @Test("Unity 目录自动排除 CrashHandler 并按需追加 -force-d3d11；陌生多 EXE 仍不猜选")
    func unityDetectionAndForceD3D11() throws {
        let folder = try fixture(); defer { try? FileManager.default.removeItem(at: folder) }
        let gameExe = folder.appendingPathComponent("MyUnityGame.exe")
        let crash64 = folder.appendingPathComponent("UnityCrashHandler64.exe")
        let crash32 = folder.appendingPathComponent("UnityCrashHandler32.exe")
        try wineTestPE().write(to: gameExe)
        try wineTestPE().write(to: crash64)
        try wineTestPE().write(to: crash32)

        // 缺少 Unity 特征时不自动排除 CrashHandler
        #expect(WineRuntime.primaryExecutables(in: folder.path).count == 3)

        // 补齐 UnityPlayer.dll 与 *_Data 目录后自动排除 CrashHandler
        try Data().write(to: folder.appendingPathComponent("UnityPlayer.dll"))
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("MyUnityGame_Data"), withIntermediateDirectories: true)
        #expect(WineRuntime.isUnityFolder(folder.path))
        #expect(WineRuntime.primaryExecutables(in: folder.path) == [gameExe.path])
        #expect(try WineRuntime.resolveEntry(folder: folder.path, selected: nil).get() == gameExe.path)
        #expect(GameImport.inspect(selectedPath: folder.appendingPathComponent("UnityPlayer.dll").path).entryPath == gameExe.path)

        // 存在 D3D12Core.dll 时 auto 自动追加 -force-d3d11
        let d3d12Dir = folder.appendingPathComponent("D3D12")
        try FileManager.default.createDirectory(at: d3d12Dir, withIntermediateDirectories: true)
        try Data().write(to: d3d12Dir.appendingPathComponent("D3D12Core.dll"))
        let autoCtx = LaunchContext(folder: folder.path, gamePath: "", gameArgs: [:],
                                    gameTitle: "Unity", dataDir: folder.path, arch: "arm64", gameID: "u1")
        let autoPlan = try WineRuntime.plan(autoCtx, fileExists: { _ in true },
                                            listDir: { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }).get()
        #expect(autoPlan.args == [gameExe.path, "-force-d3d11"])

        // 用户已显式传 -force-vulkan 或关闭 forceD3D11 时不重复追加
        let customCtx = LaunchContext(folder: folder.path, gamePath: gameExe.path,
                                      gameArgs: ["arguments": .array([.string("-force-vulkan")])],
                                      gameTitle: "Unity", dataDir: folder.path, arch: "arm64", gameID: "u1")
        let customPlan = try WineRuntime.plan(customCtx, fileExists: { _ in true },
                                              listDir: { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }).get()
        #expect(customPlan.args == [gameExe.path, "-force-vulkan"])

        let offCtx = LaunchContext(folder: folder.path, gamePath: gameExe.path,
                                   gameArgs: ["forceD3D11": .string("off")],
                                   gameTitle: "Unity", dataDir: folder.path, arch: "arm64", gameID: "u1")
        let offPlan = try WineRuntime.plan(offCtx, fileExists: { _ in true },
                                           listDir: { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }).get()
        #expect(offPlan.args == [gameExe.path])

        // 存在其他陌生 EXE 时仍拒绝猜测
        try wineTestPE().write(to: folder.appendingPathComponent("Launcher.exe"))
        #expect(WineRuntime.primaryExecutables(in: folder.path).count == 2)
        #expect(throws: (any Error).self) { try WineRuntime.resolveEntry(folder: folder.path, selected: nil).get() }
    }

    @Test("中日文字体映射完整，已有容器支持安全重修而不破坏 system.reg")
    func cjkFontsAndRepair() throws {
        let folder = try fixture(); defer { try? FileManager.default.removeItem(at: folder) }
        let prefix = folder.appendingPathComponent("prefix").path
        let families = ["STHeiti", "Hiragino Kaku Gothic ProN", "Hiragino Mincho ProN"]
        try WineRuntime.prepareFonts(prefix: prefix, availableFamilies: families)
        let registry = try String(contentsOfFile: prefix + ".fonts.reg", encoding: .utf16)
        #expect(registry.contains("\"SimSun\"=\"STHeiti\""))
        #expect(registry.contains("\"MS Gothic\"=\"Hiragino Kaku Gothic ProN\""))
        #expect(registry.contains("\"MS PGothic\"=\"Hiragino Kaku Gothic ProN\""))
        #expect(registry.contains("\"Meiryo\"=\"Hiragino Kaku Gothic ProN\""))
        #expect(registry.contains("\"Yu Gothic\"=\"Hiragino Kaku Gothic ProN\""))
        #expect(registry.contains("\"MS Mincho\"=\"Hiragino Mincho ProN\""))
        #expect(registry.contains("\"MS PMincho\"=\"Hiragino Mincho ProN\""))
        try FileManager.default.removeItem(atPath: prefix + ".fonts.reg")

        try FileManager.default.createDirectory(atPath: prefix, withIntermediateDirectories: true)
        try Data("user config".utf8).write(to: URL(fileURLWithPath: prefix + "/system.reg"))
        try WineRuntime.prepareFonts(prefix: prefix, availableFamilies: families)
        #expect(!FileManager.default.fileExists(atPath: prefix + ".fonts.reg"))

        try WineRuntime.repairFonts(prefix: prefix, availableFamilies: families)
        #expect(FileManager.default.fileExists(atPath: prefix + ".fonts.reg"))
        #expect(try String(contentsOfFile: prefix + "/system.reg", encoding: .utf8) == "user config")
    }

    @Test("下载校验失败不解压，不覆盖已有运行时")
    func checksum() async throws {
        let folder = try fixture(); defer { try? FileManager.default.removeItem(at: folder) }
        let old = folder.appendingPathComponent("deps/runtime/keep.txt")
        try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("old".utf8).write(to: old)
        let env = InstallEnvironment(download: { _, destination, _ in
            try Data("corrupt".utf8).write(to: URL(fileURLWithPath: destination)); return 7
        }, extract: { _, _ in Issue.record("校验失败不应解压") })
        do {
            _ = try await EngineInstaller.install(root: folder.path,
                dependencies: [("runtime", .init(builds: ["universal": .init(link: "https://example.com/wine.tar.xz", unzip: true, sha256: String(repeating: "0", count: 64))]))],
                env: env, arch: "x64")
            Issue.record("校验失败应抛错")
        } catch { #expect((error as? InstallError)?.message.contains("SHA-256") == true) }
        #expect(try String(contentsOf: old, encoding: .utf8) == "old")
    }
    @Test("更新下载失败保留原 Wine；字体默认值不覆盖已有环境")
    func updateAndFonts() async throws {
        let folder = try fixture(); defer { try? FileManager.default.removeItem(at: folder) }
        let module = folder.appendingPathComponent("modules/wine")
        let old = module.appendingPathComponent("deps/wine/old")
        try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("old".utf8).write(to: old)
        let spec = DependencySpec(builds: ["universal": .init(link: "https://example.com/wine.tar.xz", unzip: true)])
        let env = InstallEnvironment(download: { _, _, _ in throw URLError(.notConnectedToInternet) },
                                     extract: { _, _ in Issue.record("下载失败不应解压") })
        do {
            _ = try await EngineInstaller.update(root: module.path, previousDependencies: [("wine", spec)],
                newDependencies: [("wine", spec)], env: env, arch: "x64")
            Issue.record("失败更新不应返回成功")
        } catch { }
        #expect(try String(contentsOf: old, encoding: .utf8) == "old")
        let prefix = folder.appendingPathComponent("prefix").path
        try WineRuntime.prepareFonts(prefix: prefix)
        if FileManager.default.fileExists(atPath: prefix + ".fonts.reg") {
            let registry = try String(contentsOfFile: prefix + ".fonts.reg", encoding: .utf16)
            #expect(["STHeiti", "Heiti SC", "Hiragino Sans GB"].contains { registry.contains("\"Tahoma\"=\"\($0)\"") })
            try FileManager.default.removeItem(atPath: prefix + ".fonts.reg")
        }
        try FileManager.default.createDirectory(atPath: prefix, withIntermediateDirectories: true)
        try Data("user config".utf8).write(to: URL(fileURLWithPath: prefix + "/system.reg"))
        try WineRuntime.prepareFonts(prefix: prefix)
        #expect(!FileManager.default.fileExists(atPath: prefix + ".fonts.reg"))
        #expect(try String(contentsOfFile: prefix + "/system.reg", encoding: .utf8) == "user config")
    }

    @Test("真实 Wine 包校验、安装及 32／64 位程序运行", .enabled(if: ProcessInfo.processInfo.environment["TSUMIGEYA_WINE_TEST_ARCHIVE"] != nil))
    func realPackage() async throws {
        guard let archive = ProcessInfo.processInfo.environment["TSUMIGEYA_WINE_TEST_ARCHIVE"] else { return }
        let dxmtArchive = ProcessInfo.processInfo.environment["TSUMIGEYA_DXMT_TEST_ARCHIVE"]
        let folder = try fixture(); defer { try? FileManager.default.removeItem(at: folder) }
        let module = folder.appendingPathComponent("modules/wine")
        let deps = EngineDependencies.dependencies(for: "wine").filter { $0.name == "wine" || dxmtArchive != nil }
        let env = InstallEnvironment(download: { url, destination, _ in
            let source = url.contains("dxmt") ? (dxmtArchive ?? archive) : archive
            try FileManager.default.copyItem(atPath: source, toPath: destination)
            return (try FileManager.default.attributesOfItem(atPath: destination)[.size] as? NSNumber)?.int64Value ?? 0
        }, extract: { archive, destination in try Extract.extractArchive(archive: archive, to: destination) })
        _ = try await EngineInstaller.install(root: module.path, dependencies: deps, env: env, arch: Arch.current().rawValue)
        let wineBinary = WineRuntime.binary(folder.path)
        #expect(FileManager.default.isExecutableFile(atPath: wineBinary))
        #expect(EngineStatus.scan(dataDir: folder.path).first { $0.id == "wine" }?.installed == true)
        let wineRoot = ((wineBinary as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        for architecture in ["x86_64-windows", "i386-windows"] {
            let gameFolder = folder.appendingPathComponent(architecture)
            try FileManager.default.createDirectory(at: gameFolder, withIntermediateDirectories: true)
            let cmd = gameFolder.appendingPathComponent("命令行.exe")
            let source = URL(fileURLWithPath: wineRoot).appendingPathComponent("lib/wine/" + architecture + "/cmd.exe")
            try FileManager.default.copyItem(at: source, to: cmd)
            let context = LaunchContext(folder: gameFolder.path, gamePath: cmd.path,
                gameArgs: ["arguments": .array([.string("/c"), .string("echo wine-" + architecture + ">result.txt")])],
                gameTitle: "Windows 控制台", dataDir: folder.path, arch: Arch.current().rawValue, gameID: architecture)
            let plan = try LaunchPlanner.plan(engine: "wine", context: context).get()
            let outcome = Launcher.launch(plan)
            let pid = try #require(outcome.pid)
            defer { if RunningProcesses().isAlive(pid: pid) { RunningProcesses().terminate(pid: pid) } }
            let deadline = Date().addingTimeInterval(90)
            while RunningProcesses().isAlive(pid: pid), Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
            let logPath = WineRuntime.lastLaunchLogPath(dataDir: folder.path, folder: gameFolder.path, gameID: architecture)
            let log = (try? String(contentsOfFile: logPath, encoding: .utf8)) ?? "无日志"
            try #require(!RunningProcesses().isAlive(pid: pid), "Windows 程序未正常退出：\(log)")
            #expect(WineRuntime.lastExit(dataDir: folder.path, folder: gameFolder.path, gameID: architecture) == 0)
            #expect(try String(contentsOf: gameFolder.appendingPathComponent("result.txt"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "wine-" + architecture)
        }
    }

    @Test("监护等待派生程序，停止仅清理当前 Wine 环境，传参不经 shell 展开")
    func supervisor() throws {
        let folder = try fixture(); defer { try? FileManager.default.removeItem(at: folder) }
        let wine = folder.appendingPathComponent("wine")
        let server = folder.appendingPathComponent("wineserver")
        try "#!/bin/sh\nprintf '%s\\n' \"$@\" > \"$WINEPREFIX.args\"\nexit 0\n".write(to: wine, atomically: true, encoding: .utf8)
        let fakeServer = """
        #!/bin/sh
        trap 'exit 0' TERM INT
        if [ "$1" = -k ]; then
            touch "$WINEPREFIX.done"
            touch "$WINEPREFIX.stopped"
            exit 0
        fi
        if [ "$1" = -w ] && [ ! -f "$WINEPREFIX.done" ]; then
            printf '%s\\n' "$$" > "$WINEPREFIX.waiter.pid"
            i=0
            while [ "$i" -lt 200 ] && [ -d "$WINEPREFIX" ] && [ ! -f "$WINEPREFIX.done" ]; do
                i=$((i + 1))
                sleep 0.05
            done
        fi
        """
        try (fakeServer + "\n").write(to: server, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wine.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: server.path)
        let prefix = folder.appendingPathComponent("环境 空格").path
        try FileManager.default.createDirectory(atPath: prefix, withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: prefix + "/system.reg"))
        let plan = LaunchPlan(binary: wine.path, args: ["a b", "$(touch nope)"], cwd: folder.path, engine: "wine", environment: ["WINEPREFIX": prefix])
        let capture = folder.appendingPathComponent("supervisor.log").path
        let outcome = Launcher.launch(plan, captureStdio: capture)
        let pid = try #require(outcome.pid)
        let deadline = Date().addingTimeInterval(3)
        while !FileManager.default.fileExists(atPath: prefix + ".waiter.pid"), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        let log = (try? String(contentsOfFile: capture, encoding: .utf8)) ?? "无日志"
        try #require(FileManager.default.fileExists(atPath: prefix + ".args"), "Wine 监护没有运行入口：\(log)")
        let waiterPid = try #require(Int32((try String(contentsOfFile: prefix + ".waiter.pid", encoding: .utf8)).trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(RunningProcesses().isAlive(pid: pid))
        let args = try String(contentsOfFile: prefix + ".args", encoding: .utf8)
        #expect(args == "a b\n$(touch nope)\n")
        #expect(try String(contentsOfFile: WineRuntime.phasePath(for: prefix), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "running")
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("nope").path))
        #expect(RunningProcesses().terminate(pid: pid, graceSeconds: 3))
        #expect(!RunningProcesses().isAlive(pid: waiterPid))
        #expect(FileManager.default.fileExists(atPath: prefix + ".stopped"))
        #expect(!FileManager.default.fileExists(atPath: WineRuntime.phasePath(for: prefix)))
        #expect(try String(contentsOfFile: prefix + ".exit", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "143")
    }

    @Test("监护首次初始化写入 initializing 阶段并将输出覆写到 last-launch.log")
    func supervisorPhaseAndLog() throws {
        let folder = try fixture(); defer { try? FileManager.default.removeItem(at: folder) }
        let wine = folder.appendingPathComponent("wine")
        let server = folder.appendingPathComponent("wineserver")
        let fakeWine = """
        #!/bin/sh
        if [ "$1" = "wineboot" ]; then
            cat "$WINEPREFIX.phase" > "$WINEPREFIX.boot.phase"
            mkdir -p "$WINEPREFIX"
            echo "boot-output" >&2
            touch "$WINEPREFIX/system.reg"
            exit 0
        fi
        if [ "$1" = "regedit" ]; then
            echo "regedit-output" >&2
            exit 0
        fi
        cat "$WINEPREFIX.phase" > "$WINEPREFIX.run.phase"
        echo "game-output" >&2
        exit 0
        """
        try (fakeWine + "\n").write(to: wine, atomically: true, encoding: .utf8)
        try "#!/bin/sh\nexit 0\n".write(to: server, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wine.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: server.path)
        let prefix = folder.appendingPathComponent("fresh-prefix").path
        let plan = LaunchPlan(binary: wine.path, args: ["Game.exe"], cwd: folder.path, engine: "wine", environment: ["WINEPREFIX": prefix])
        let outcome = Launcher.launch(plan)
        let pid = try #require(outcome.pid)
        let deadline = Date().addingTimeInterval(5)
        while RunningProcesses().isAlive(pid: pid), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        #expect(!RunningProcesses().isAlive(pid: pid))
        #expect(try String(contentsOfFile: prefix + ".boot.phase", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "initializing")
        #expect(try String(contentsOfFile: prefix + ".run.phase", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "running")
        #expect(!FileManager.default.fileExists(atPath: WineRuntime.phasePath(for: prefix)))
        let log = try String(contentsOfFile: prefix + ".last-launch.log", encoding: .utf8)
        #expect(log.contains("boot-output"))
        #expect(log.contains("game-output"))
    }

    @Test("原生高频设置解析、DLL 覆盖合并与自定义环境变量保护")
    func phase2OptionsAndOverrides() throws {
        let dataDir = try fixture(); defer { try? FileManager.default.removeItem(at: dataDir) }
        let args: [String: JSONValue] = [
            "retinaMode": .bool(true),
            "virtualDesktop": .string("1280x720"),
            "windowsVersion": .string("win7"),
            "bepInExCompat": .bool(true),
            "dllOverrides": .array([.string("d3d9=n,b"), .string("winhttp=n")]),
            "customEnvironment": .array([
                .string("DXMT_HUD=1"),
                .string("WINEPREFIX=/tmp/hijack"),
                .string("FOO=bar=baz"),
            ]),
        ]
        let options = try WineRuntime.parseOptions(from: args).get()
        #expect(options.retinaMode == true)
        #expect(options.virtualDesktop == .hd720)
        #expect(options.windowsVersion == .win7)
        #expect(options.bepInExCompat == true)
        #expect(options.dllOverrides == ["d3d9=n,b", "winhttp=n"])
        #expect(options.customEnvironment["DXMT_HUD"] == "1")
        #expect(options.customEnvironment["FOO"] == "bar=baz")

        let backend = ManagedWineBackend(dataDir: dataDir.path)
        let prefix = dataDir.appendingPathComponent("prefix").path
        let env = backend.environment(prefix: prefix, options: options, fileExists: { _ in false })
        #expect(env["WINEPREFIX"] == prefix)
        #expect(env["DXMT_HUD"] == "1")
        #expect(env["FOO"] == "bar=baz")
        // winemenubuilder.exe=d 保留；用户自定义 winhttp=n 覆盖 bepInExCompat 的 winhttp=n,b
        #expect(env["WINEDLLOVERRIDES"] == "winemenubuilder.exe=d;winhttp=n;d3d9=n,b")

        // 仅开启 BepInEx 开关时自动注入 winhttp=n,b
        let bepOnly = WineLaunchOptions(bepInExCompat: true)
        let bepEnv = backend.environment(prefix: prefix, options: bepOnly, fileExists: { _ in false })
        #expect(bepEnv["WINEDLLOVERRIDES"] == "winemenubuilder.exe=d;winhttp=n,b")

        // 非法 DLL 覆盖与非法环境变量被拒绝
        #expect(throws: (any Error).self) {
            try WineRuntime.parseOptions(from: ["dllOverrides": .array([.string("winhttp")])]).get()
        }
        #expect(throws: (any Error).self) {
            try WineRuntime.parseOptions(from: ["customEnvironment": .array([.string("NO_EQUALS")])]).get()
        }
    }

    @Test("配置注册表幂等生成与监护应用")
    func configRegistryIdempotent() throws {
        let folder = try fixture(); defer { try? FileManager.default.removeItem(at: folder) }
        let prefix = folder.appendingPathComponent("prefix").path
        try FileManager.default.createDirectory(atPath: prefix, withIntermediateDirectories: true)
        try Data().write(to: URL(fileURLWithPath: prefix + "/system.reg"))

        let optA = WineLaunchOptions(retinaMode: true, virtualDesktop: .hd720, windowsVersion: .win7)
        let regA = WineRuntime.configRegistryContent(for: optA)
        #expect(regA.contains("\"Version\"=\"win7\""))
        #expect(regA.contains("\"RetinaMode\"=\"Y\""))
        #expect(regA.contains("\"Desktop\"=\"Default\""))
        #expect(regA.contains("\"Default\"=\"1280x720\""))

        // 首次写出 .config.reg
        #expect(try WineRuntime.prepareConfigRegistry(prefix: prefix, options: optA) == true)
        #expect(FileManager.default.fileExists(atPath: WineRuntime.configRegistryPath(for: prefix)))

        // 模拟 supervisor 应用后移至 .config.reg.applied
        try FileManager.default.moveItem(
            atPath: WineRuntime.configRegistryPath(for: prefix),
            toPath: WineRuntime.configRegistryAppliedPath(for: prefix)
        )
        // 相同配置再次准备应幂等跳过
        #expect(try WineRuntime.prepareConfigRegistry(prefix: prefix, options: optA) == false)
        #expect(!FileManager.default.fileExists(atPath: WineRuntime.configRegistryPath(for: prefix)))

        // 关闭虚拟桌面后内容变化，应重新写出并移除 Desktop 键
        let optB = WineLaunchOptions(retinaMode: false, virtualDesktop: .off, windowsVersion: .winxp)
        let regB = WineRuntime.configRegistryContent(for: optB)
        #expect(regB.contains("\"Version\"=\"winxp\""))
        #expect(regB.contains("\"RetinaMode\"=\"N\""))
        #expect(regB.contains("\"Desktop\"=-"))
        #expect(try WineRuntime.prepareConfigRegistry(prefix: prefix, options: optB) == true)
        #expect(FileManager.default.fileExists(atPath: WineRuntime.configRegistryPath(for: prefix)))
    }

    @Test("容器磁盘统计、安全路径校验与删除游戏同步清理孤儿容器")
    func prefixLifecycleAndOrphanCleanup() throws {
        let dataDir = try fixture(); defer { try? FileManager.default.removeItem(at: dataDir) }
        let gameDirA = dataDir.appendingPathComponent("gameA")
        let gameDirB = dataDir.appendingPathComponent("gameB")
        try FileManager.default.createDirectory(at: gameDirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: gameDirB, withIntermediateDirectories: true)
        try wineTestPE().write(to: gameDirA.appendingPathComponent("A.exe"))
        try wineTestPE().write(to: gameDirB.appendingPathComponent("B.exe"))

        let lib = GameLibraryFile(dataDir: dataDir.path)
        _ = try lib.add(title: "游戏A", folder: gameDirA.path, engine: "wine")
        let map = try lib.add(title: "游戏B", folder: gameDirB.path, engine: "wine")
        let gameA = try #require(map.ordered.first { $0.gameTitle == "游戏A" })
        let gameB = try #require(map.ordered.first { $0.gameTitle == "游戏B" })

        let prefixA = WineRuntime.prefix(dataDir: dataDir.path, folder: gameDirA.path, gameID: gameA.wineEnvironmentIdentity)
        let prefixB = WineRuntime.prefix(dataDir: dataDir.path, folder: gameDirB.path, gameID: gameB.wineEnvironmentIdentity)
        #expect(WinePrefixManager.isSafeManagedPrefix(prefixA, in: dataDir.path))
        #expect(!WinePrefixManager.isSafeManagedPrefix(dataDir.path, in: dataDir.path))
        #expect(!WinePrefixManager.isSafeManagedPrefix(dataDir.appendingPathComponent("wine-prefixes/not-a-hash").path, in: dataDir.path))

        try FileManager.default.createDirectory(atPath: prefixA + "/drive_c", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: prefixB + "/drive_c", withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 4096).write(to: URL(fileURLWithPath: prefixA + "/drive_c/data.bin"))
        try Data("log".utf8).write(to: URL(fileURLWithPath: prefixA + ".last-launch.log"))
        try Data("0\n".utf8).write(to: URL(fileURLWithPath: prefixA + ".exit"))
        try Data(repeating: 0x42, count: 1024).write(to: URL(fileURLWithPath: prefixB + "/drive_c/keep.bin"))

        #expect(WinePrefixManager.diskUsage(prefix: prefixA) >= 4096)

        // 删除游戏 A：应清理 prefixA 及附属文件，但保留 prefixB
        let report = lib.remove(gameA)
        #expect(report.failure == nil)
        #expect(!FileManager.default.fileExists(atPath: prefixA))
        #expect(!FileManager.default.fileExists(atPath: prefixA + ".last-launch.log"))
        #expect(!FileManager.default.fileExists(atPath: prefixA + ".exit"))
        #expect(FileManager.default.fileExists(atPath: prefixB + "/drive_c/keep.bin"))
    }

    @Test("运行库补齐支持缓存命中、SHA-256 校验拦截与安装记录持久化")
    func runtimePackagesCacheChecksumAndInstall() async throws {
        struct MockTransport: DownloadTransport {
            let payload: Data
            let counter: OSAllocatedUnfairLock<Int>
            func open(_ url: String) async throws -> DownloadResponse {
                counter.withLock { $0 += 1 }
                let data = payload
                let stream = AsyncThrowingStream<Data, any Error> { continuation in
                    continuation.yield(data)
                    continuation.finish()
                }
                return DownloadResponse(
                    statusCode: 200,
                    totalBytes: Int64(data.count),
                    bytes: stream,
                    cancel: {}
                )
            }
        }

        let dataDir = try fixture(); defer { try? FileManager.default.removeItem(at: dataDir) }
        let gameDir = dataDir.appendingPathComponent("game")
        try FileManager.default.createDirectory(at: gameDir, withIntermediateDirectories: true)
        let wineDir = dataDir.appendingPathComponent("modules/wine/deps/wine/wswine.bundle/bin")
        try FileManager.default.createDirectory(at: wineDir, withIntermediateDirectories: true)
        try Data().write(to: wineDir.appendingPathComponent("wine"))
        try Data().write(to: wineDir.appendingPathComponent("wineserver"))

        let goodBytes = Data("mock-installer-payload".utf8)
        let goodHash = SHA256.hex(Array(goodBytes))
        let testPkg = WineRuntimePackage(
            id: .vcredist,
            version: "test-1.0",
            assets: [
                WineRuntimeAsset(
                    filename: "mock_vcredist.exe",
                    url: "https://example.invalid/mock_vcredist.exe",
                    sha256: goodHash,
                    installArgs: ["/install", "/quiet", "/norestart"],
                    acceptedExitCodes: [0, 3010]
                ),
            ]
        )

        // 1. 校验失败应报错且不落盘到缓存目标
        let badTransport = MockTransport(payload: Data("corrupted".utf8), counter: OSAllocatedUnfairLock(initialState: 0))
        await #expect(throws: WineRuntimeInstallError.self) {
            try await WineRuntimePackages.install(
                package: testPkg,
                dataDir: dataDir.path,
                folder: gameDir.path,
                gameID: "g1",
                transport: badTransport,
                runner: { _ in 0 }
            )
        }
        let cachePath = (WineRuntimePackages.cacheDir(dataDir: dataDir.path) as NSString)
            .appendingPathComponent("mock_vcredist.exe")
        #expect(!FileManager.default.fileExists(atPath: cachePath))

        // 2. 首次正常安装：下载 1 次，runner 收到静音参数，并持久化已安装记录
        let downloads = OSAllocatedUnfairLock(initialState: 0)
        let goodTransport = MockTransport(payload: goodBytes, counter: downloads)
        let recordedArgs = OSAllocatedUnfairLock<[String]>(initialState: [])

        try await WineRuntimePackages.install(
            package: testPkg,
            dataDir: dataDir.path,
            folder: gameDir.path,
            gameID: "g1",
            transport: goodTransport,
            runner: { cmd in
                recordedArgs.withLock { $0 = cmd.arguments }
                return 3010
            }
        )
        #expect(downloads.withLock { $0 } == 1)
        #expect(recordedArgs.withLock { $0 } == [cachePath, "/install", "/quiet", "/norestart"])
        let prefix = WineRuntime.prefix(dataDir: dataDir.path, folder: gameDir.path, gameID: "g1")
        let installed = WineRuntimePackages.installedRecords(prefix: prefix)
        #expect(installed[.vcredist]?.version == "test-1.0")

        // 3. 再次安装应命中本地缓存（下载次数仍为 1）
        try await WineRuntimePackages.install(
            package: testPkg,
            dataDir: dataDir.path,
            folder: gameDir.path,
            gameID: "g1",
            transport: goodTransport,
            runner: { _ in 0 }
        )
        #expect(downloads.withLock { $0 } == 1)
    }

    @Test("CrossOver 自动探测、自定义外部 Wine 校验与多后端解析")
    func multiBackendDetectionAndResolution() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }

        // 1. 模拟本机 CrossOver.app
        let cxApp = root.appendingPathComponent("CrossOver.app")
        let cxBin = cxApp.appendingPathComponent("Contents/SharedSupport/CrossOver/bin")
        try FileManager.default.createDirectory(at: cxBin, withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: cxBin.appendingPathComponent("wine"))
        try Data("#!/bin/sh\n".utf8).write(to: cxBin.appendingPathComponent("wineserver"))
        let plist: NSDictionary = ["CFBundleShortVersionString": "25.0.1"]
        plist.write(to: cxApp.appendingPathComponent("Contents/Info.plist"), atomically: true)

        let detected = CrossOverWineBackend.detect(searchPaths: [cxApp.path])
        #expect(detected?.version == "25.0.1")
        #expect(detected?.displayName == "CrossOver 25.0.1")
        let cxEnv = detected?.environment(prefix: "/tmp/p", options: WineLaunchOptions()) ?? [:]
        #expect(cxEnv["WINEPREFIX"] == "/tmp/p")
        #expect(cxEnv["WINEDLLPATH"] == nil)
        #expect(cxEnv["TSUMIGEYA_WINE_FRAMEWORKS"] == nil)

        // 2. 自定义外部 Wine 路径校验
        let customBin = root.appendingPathComponent("custom-wine/bin")
        try FileManager.default.createDirectory(at: customBin, withIntermediateDirectories: true)
        let customWine = customBin.appendingPathComponent("wine")
        let customServer = customBin.appendingPathComponent("wineserver")
        try Data("#!/bin/sh\n".utf8).write(to: customWine)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: customWine.path)
        if case .missingWineserver = CustomWineBackend.validate(path: customBin.path) {
            // expected
        } else {
            Issue.record("缺少 wineserver 时应报告 missingWineserver")
        }
        try Data("#!/bin/sh\n".utf8).write(to: customServer)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: customServer.path)
        if case .valid(let bin, let srv) = CustomWineBackend.validate(path: root.appendingPathComponent("custom-wine").path) {
            #expect(bin == customWine.path)
            #expect(srv == customServer.path)
        } else {
            Issue.record("完整自定义 Wine 目录应通过校验")
        }

        // 3. 全局默认 + 单游戏覆盖 + 隔离前缀
        let config = WineBackendConfiguration(
            defaultBackend: .managed,
            customPath: customBin.path,
            crossOverSearchPaths: [cxApp.path]
        )
        let managedPrefix = WineRuntime.prefix(dataDir: root.path, folder: "/g", gameID: "id1", backendID: "managed")
        let cxPrefix = WineRuntime.prefix(dataDir: root.path, folder: "/g", gameID: "id1", backendID: "crossover")
        let customPrefix = WineRuntime.prefix(dataDir: root.path, folder: "/g", gameID: "id1", backendID: "custom")
        #expect(managedPrefix != cxPrefix)
        #expect(cxPrefix.hasSuffix("-crossover"))
        #expect(customPrefix.hasSuffix("-custom"))
        #expect(WinePrefixManager.isSafeManagedPrefix(managedPrefix, in: root.path))
        #expect(WinePrefixManager.isSafeManagedPrefix(cxPrefix, in: root.path))
        #expect(WinePrefixManager.isSafeManagedPrefix(customPrefix, in: root.path))
        #expect(!WinePrefixManager.isSafeManagedPrefix(managedPrefix + "-unknown", in: root.path))

        let gameDir = root.appendingPathComponent("d3d12-game")
        let d3d12Dir = gameDir.appendingPathComponent("D3D12")
        try FileManager.default.createDirectory(at: d3d12Dir, withIntermediateDirectories: true)
        try Data().write(to: gameDir.appendingPathComponent("UnityPlayer.dll"))
        try FileManager.default.createDirectory(at: gameDir.appendingPathComponent("Game_Data"), withIntermediateDirectories: true)
        try Data().write(to: d3d12Dir.appendingPathComponent("D3D12Core.dll"))
        let exe = gameDir.appendingPathComponent("Game.exe")
        try wineTestPE().write(to: exe)

        let ctx = LaunchContext(
            folder: gameDir.path,
            gamePath: exe.path,
            gameArgs: ["wineBackend": .string("crossover")],
            gameTitle: "D3D12Game",
            dataDir: root.path,
            arch: "arm64",
            gameID: "id1",
            wineBackendConfiguration: config
        )
        let plan = try WineRuntime.plan(
            ctx,
            fileExists: { FileManager.default.fileExists(atPath: $0) },
            listDir: { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
        ).get()
        #expect(plan.binary == cxBin.appendingPathComponent("wine").path)
        #expect(plan.environment["WINEPREFIX"] == cxPrefix)
        #expect(!plan.args.contains("-force-d3d11"), "CrossOver 后端自动模式下不强制降级 D3D11")

        // 4. 启动自检：内置后端 + D3D12 + 本机有 CrossOver 时应给出友好提示
        let record = GameRecord(id: "id1", gameTitle: "D3D12Game", gamePath: exe.path, gameEngine: "wine", gameArgs: [:])
        let diagnosis = LaunchDiagnostics.inspect(
            game: record,
            dataDir: root.path,
            arch: "x64",
            wineBackendConfiguration: config,
            crossOverAvailable: true
        )
        #expect(diagnosis.items.contains { $0.id == "wine-backend" })
        #expect(diagnosis.items.contains { $0.id == "wine-runtime-config" })
        #expect(diagnosis.items.contains { $0.id == "wine-d3d12-crossover" })
    }

    @Test("DXMT 叠层 bundle 生成、按图形后端选二进制，以及已有容器图形 DLL 同步")
    func dxmtBundleOverlayAndSyncGraphicsDLLs() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let exe = root.appendingPathComponent("Game.exe")
        try wineTestPE().write(to: exe)

        let wsBundle = root.appendingPathComponent("modules/wine/deps/wine/wswine.bundle")
        try FileManager.default.createDirectory(at: wsBundle.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wsBundle.appendingPathComponent("lib/wine/x86_64-windows"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wsBundle.appendingPathComponent("lib/wine/x86_64-unix"), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: wsBundle.appendingPathComponent("bin/wine"))
        try Data("#!/bin/sh\n".utf8).write(to: wsBundle.appendingPathComponent("bin/wineserver"))
        try Data("wined3d-d3d11".utf8).write(to: wsBundle.appendingPathComponent("lib/wine/x86_64-windows/d3d11.dll"))
        try Data("wined3d-dxgi".utf8).write(to: wsBundle.appendingPathComponent("lib/wine/x86_64-windows/dxgi.dll"))

        let dxmtRoot = root.appendingPathComponent("modules/wine/deps/dxmt/v0.80")
        try FileManager.default.createDirectory(at: dxmtRoot.appendingPathComponent("x86_64-windows"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dxmtRoot.appendingPathComponent("x86_64-unix"), withIntermediateDirectories: true)
        try Data("dxmt-d3d11-larger-payload".utf8).write(to: dxmtRoot.appendingPathComponent("x86_64-windows/d3d11.dll"))
        try Data("dxmt-dxgi-larger-payload".utf8).write(to: dxmtRoot.appendingPathComponent("x86_64-windows/dxgi.dll"))
        try Data("dxmt-winemetal".utf8).write(to: dxmtRoot.appendingPathComponent("x86_64-windows/winemetal.dll"))
        try Data("winemetal-so".utf8).write(to: dxmtRoot.appendingPathComponent("x86_64-unix/winemetal.so"))

        let ctx = LaunchContext(
            folder: root.path, gamePath: exe.path, gameArgs: [:],
            gameTitle: "UnityGame", dataDir: root.path, arch: "arm64", gameID: "u1"
        )
        let dxmtPlan = try WineRuntime.plan(
            ctx,
            fileExists: { FileManager.default.fileExists(atPath: $0) },
            listDir: { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] },
            performPreparation: true
        ).get()
        #expect(dxmtPlan.binary.hasSuffix("/wswine-dxmt.bundle/bin/wine"))

        let prefix = root.appendingPathComponent("wine-prefixes/p1")
        let sys32 = prefix.appendingPathComponent("drive_c/windows/system32")
        try FileManager.default.createDirectory(at: sys32, withIntermediateDirectories: true)
        try Data("wined3d-d3d11".utf8).write(to: sys32.appendingPathComponent("d3d11.dll"))

        ManagedWineBackend.syncGraphicsDLLs(forBinary: dxmtPlan.binary, prefix: prefix.path)
        #expect(try Data(contentsOf: sys32.appendingPathComponent("d3d11.dll")) == Data("dxmt-d3d11-larger-payload".utf8))
        #expect(try Data(contentsOf: sys32.appendingPathComponent("winemetal.dll")) == Data("dxmt-winemetal".utf8))

        let wined3dCtx = LaunchContext(
            folder: root.path, gamePath: exe.path, gameArgs: ["graphicsBackend": .string("wined3d")],
            gameTitle: "UnityGame", dataDir: root.path, arch: "arm64", gameID: "u1"
        )
        let wined3dPlan = try WineRuntime.plan(
            wined3dCtx,
            fileExists: { FileManager.default.fileExists(atPath: $0) },
            listDir: { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] },
            performPreparation: true
        ).get()
        #expect(wined3dPlan.binary.hasSuffix("/wswine.bundle/bin/wine"))
        ManagedWineBackend.syncGraphicsDLLs(forBinary: wined3dPlan.binary, prefix: prefix.path)
        #expect(try Data(contentsOf: sys32.appendingPathComponent("d3d11.dll")) == Data("wined3d-d3d11".utf8))
    }

    @Test("CrossOver 优先使用 bin/wineloader 并注入 CX_ROOT 与共享库路径")
    func crossOverPrefersWineloaderAndExportsRoot() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let cxRoot = root.appendingPathComponent("CrossOver.app/Contents/SharedSupport/CrossOver")
        try FileManager.default.createDirectory(at: cxRoot.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cxRoot.appendingPathComponent("lib"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cxRoot.appendingPathComponent("lib64"), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: cxRoot.appendingPathComponent("bin/wine"))
        try Data("#!/bin/sh\n".utf8).write(to: cxRoot.appendingPathComponent("bin/wineloader"))
        try Data("#!/bin/sh\n".utf8).write(to: cxRoot.appendingPathComponent("bin/wineserver"))

        let backend = CrossOverWineBackend(appPath: root.appendingPathComponent("CrossOver.app").path, version: "26.0")
        #expect(backend.wineBinaryPath.hasSuffix("/bin/wineloader"))
        let env = backend.environment(prefix: "/tmp/p", options: WineLaunchOptions())
        #expect(env["CX_ROOT"] == cxRoot.path)
        #expect(env["TSUMIGEYA_WINE_FRAMEWORKS"] == "\(cxRoot.path)/lib:\(cxRoot.path)/lib64")
    }

    @Test("CrossOver 自动探测支持 CrossOver Preview、变体扫描与 Launch Services 兜底")
    func crossOverDetectsPreviewVariantsAndLaunchServices() throws {
        let root = try fixture(); defer { try? FileManager.default.removeItem(at: root) }
        let userApps = root.appendingPathComponent("Applications")
        let previewApp = userApps.appendingPathComponent("CrossOver Preview.app")
        let previewBin = previewApp.appendingPathComponent("Contents/SharedSupport/CrossOver/bin")
        try FileManager.default.createDirectory(at: previewBin, withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: previewBin.appendingPathComponent("wineloader"))
        try Data("#!/bin/sh\n".utf8).write(to: previewBin.appendingPathComponent("wineserver"))
        let previewPlist: NSDictionary = [
            "CFBundleName": "CrossOver",
            "CFBundleShortVersionString": "20260401",
        ]
        previewPlist.write(to: previewApp.appendingPathComponent("Contents/Info.plist"), atomically: true)

        let searchPaths = CrossOverWineBackend.defaultSearchPaths(
            homeDirectory: root.path,
            listDir: { dir in
                if dir == "/Applications" { return ["Safari.app", "CrossOver Beta.app"] }
                return (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
            },
            launchServicesPaths: {
                [
                    "/Users/test/.Trash/CrossOver.app",
                    "/Volumes/Games/Apps/CX.app",
                    previewApp.path,
                ]
            }
        )

        #expect(searchPaths.contains("/Applications/CrossOver.app"))
        #expect(searchPaths.contains("/Applications/CrossOver Preview.app"))
        #expect(searchPaths.contains(previewApp.path))
        #expect(searchPaths.contains("/Applications/CrossOver Beta.app"))
        #expect(searchPaths.contains("/Volumes/Games/Apps/CX.app"))
        #expect(!searchPaths.contains { $0.contains(".Trash") })
        #expect(searchPaths.filter { $0 == previewApp.path }.count == 1)

        let detected = CrossOverWineBackend.detect(
            searchPaths: searchPaths,
            fileExists: { $0.hasPrefix(root.path) && FileManager.default.fileExists(atPath: $0) }
        )
        #expect(detected?.appPath == previewApp.path)
        #expect(detected?.version == "20260401")
        #expect(detected?.displayName == "CrossOver Preview 20260401")

        // Launch Services 兜底：自定义位置且改名的 .app 仍能读出 Info.plist 名称
        let customApp = root.appendingPathComponent("CustomDir/CX.app")
        let customBin = customApp.appendingPathComponent("Contents/SharedSupport/CrossOver/bin")
        try FileManager.default.createDirectory(at: customBin, withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: customBin.appendingPathComponent("wineloader"))
        try Data("#!/bin/sh\n".utf8).write(to: customBin.appendingPathComponent("wineserver"))
        let customPlist: NSDictionary = [
            "CFBundleDisplayName": "CrossOver Preview",
            "CFBundleShortVersionString": "26.1",
        ]
        customPlist.write(to: customApp.appendingPathComponent("Contents/Info.plist"), atomically: true)

        let customDetected = CrossOverWineBackend.detect(searchPaths: [customApp.path])
        #expect(customDetected?.displayName == "CrossOver Preview 26.1")
    }

}
