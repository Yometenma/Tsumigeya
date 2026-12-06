// 识别自检：对真实游戏目录跑识别，结果要与 games.json 里记录的一致。
// 单测覆盖算法语义；真实游戏目录是「识别是否成立」的实际判据。
import Foundation
import TsumigeyaCore

// MARK: - 识别自检入口

func runDetectCheck() -> Int {
    let dir = DataDir.resolve()
    let url = URL(fileURLWithPath: dir.path).appendingPathComponent("games.json")

    print("")
    print("=== 引擎识别（真实游戏）===")
    print("数据目录: \(dir.path)")

    guard case .loaded(let map) = JSONStore.load(GameMap.self, from: url) else {
        print("❌ 读不到 games.json")
        return 1
    }

    var mismatches = 0
    let ordered = map.ordered
    print("共 \(ordered.count) 个游戏\n")

    for game in ordered {
        // 【期望值】来自 games.json 里存的 gameEngine —— 那是入库时识别并记下的结果
        let expected = game.gameEngine

        // 【实际值】Swift 版按同一套规则重新识别
        guard let detected = EngineRegistry.detect(exe: game.gamePath) else {
            print("❌ id=\(game.id) \(game.gameTitle)")
            print("   路径: \(game.gamePath)")
            print("   重新识别: nil（认不出）    记录值: \(expected)")
            mismatches += 1
            continue
        }

        let match = detected.folder == expected
        let mark = match ? "✅" : "❌"
        print("\(mark) id=\(game.id)  \(game.gameTitle)")
        print("     路径      : \(game.gamePath)")
        print("     重新识别  : \(detected.folder) (\(detected.name))")
        print("     记录值    : \(expected)")

        if !match {
            // 不只看「不同」，还说清「为什么」——这是排查的关键
            print("     ⚠️ 不一致！")
            mismatches += 1
        }
        print("")
    }

    print("=== 结果 ===")
    if mismatches == 0 {
        print("✅ \(ordered.count)/\(ordered.count) 全部与记录值一致")
    } else {
        print("❌ \(mismatches)/\(ordered.count) 个不一致")
    }
    return mismatches == 0 ? 0 : 1
}

// MARK: - 已装引擎目录检查

func runInstalledCheck() -> Int {
    let dir = DataDir.resolve()
    let modulesDir = URL(fileURLWithPath: dir.path).appendingPathComponent("modules")

    print("")
    print("=== 已装引擎目录 ===")

    guard let contents = try? FileManager.default.contentsOfDirectory(
        at: modulesDir, includingPropertiesForKeys: nil) else {
        print("（没有 modules 目录）")
        return 0
    }

    let folders = contents
        .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
        .map { $0.lastPathComponent }
        .sorted()

    print("共 \(folders.count) 个：")
    var unknown: [String] = []
    for folder in folders {
        if let engine = EngineRegistry.find(folder: folder) {
            let kind = engine.launchable ? "可启动" : "只识别"
            print("  ✅ \(folder.padding(toLength: 10, withPad: " ", startingAt: 0)) \(engine.name)  [\(kind)]")
        } else {
            print("  ❓ \(folder)  ← 注册表里没有这个引擎")
            unknown.append(folder)
        }
    }

    if !unknown.isEmpty {
        print("\n⚠️ 有 \(unknown.count) 个目录对不上注册表：\(unknown.joined(separator: ", "))")
        return 1
    }
    print("\n✅ 全部对得上注册表")
    return 0
}

// MARK: - 存档探测检查

/// 用真实游戏验证存档位置探测。
///
/// 布局判据由单测覆盖；能否找到真实存档只有真实游戏能证明。
func runSaveCheck() -> Int {
    let dir = DataDir.resolve()
    print("")
    print("=== 存档位置探测（真实游戏）===")

    let url = URL(fileURLWithPath: dir.path).appendingPathComponent("games.json")
    guard case .loaded(let map) = JSONStore.load(GameMap.self, from: url) else {
        print("❌ 读不到 games.json")
        return 1
    }

    let settingsURL = URL(fileURLWithPath: dir.path).appendingPathComponent("global-settings.json")
    let globalSettings: [String: JSONValue]
    if case .loaded(let loaded) = JSONStore.load([String: JSONValue].self, from: settingsURL, quarantineCorrupt: false) {
        globalSettings = loaded
    } else {
        globalSettings = [:]
    }
    let wineBackendConfig = WineBackendConfiguration.from(settings: globalSettings)

    for game in map.ordered {
        print("")
        print("id=\(game.id)  \(game.gameTitle)  [\(game.gameEngine)]")

        let winePrefix: String?
        if WineRuntime.canonicalEngine(game.gameEngine) == "wine" {
            let backendKind = WineBackendResolver.resolveKind(
                globalDefault: wineBackendConfig.defaultBackend,
                gameSelection: WineBackendResolver.gameSelection(from: game.gameArgs)
            )
            winePrefix = WineRuntime.prefix(
                dataDir: dir.path,
                folder: DetectPath.gameDirForFiles(game.gamePath),
                gameID: game.wineEnvironmentIdentity,
                backendID: backendKind.rawValue
            )
        } else {
            winePrefix = nil
        }

        let listing = SaveStore.list(
            gamePath: game.gamePath,
            engine: game.gameEngine,
            overrideDirectory: game.saveDirectoryOverride,
            winePrefix: winePrefix,
            gameTitle: game.gameTitle
        )

        guard let saveDir = listing.dir else {
            // `nil` 有两种含义，文案必须分开：
            // 引擎探测逻辑未实现（tyrano / kirikiri），或引擎已实现但约定的存档目录都不存在（该游戏还没存过档，属正常状态）。
            // 混成一句会让用户以为程序损坏。
            let engineImplemented = ["nwjs", "mkxpz", "easyrpg", "renpy", "wine"]
                .contains(WineRuntime.canonicalEngine(game.gameEngine))
            if engineImplemented {
                print("  ⚠️ 找不到存档位置 —— 三个约定目录都不存在")
                print("     （很可能是还没在这个游戏里存过档；这不影响启动）")
            } else {
                print("  ⚠️ 这个引擎的存档位置**还没实现**（已知缺口，不是 bug）")
            }
            continue
        }

        print("  目录: \(saveDir)")
        let exists = FileManager.default.fileExists(atPath: saveDir)
        print("  存在: \(exists ? "是" : "**否**（用户还没存过档 —— 正常）")")

        if listing.items.isEmpty {
            print("  条目: 0（空）")
        } else {
            let slots = listing.items.filter { !$0.isConfig }
            let configs = listing.items.filter { $0.isConfig }
            print("  条目: \(slots.count) 个槽 + \(configs.count) 个配置")
            for item in listing.items.prefix(6) {
                let size = item.size.map { "\($0) B" } ?? "?"
                print("    \(item.isConfig ? "[配置] " : "")\(item.name)  \(size)")
            }
            if listing.items.count > 6 {
                print("    …还有 \(listing.items.count - 6) 个")
            }
        }
    }

    print("")
    print("存档位置列举完成；请与游戏内的实际存档位置核对。")
    return 0
}

// MARK: - 依赖解析检查

/// 检查每个已装引擎的 manifest 依赖表能否正确解析。
///
/// 静态验收：不下载、不安装，只验依赖名 / 架构 / 可选标记的解析结果。直接跑安装要下载 1GB+，且会写入用户 modules 目录。
func runDependencyCheck() -> Int {
    let dir = DataDir.resolve()
    print("")
    print("=== manifest 依赖解析 ===")

    let engines = ManifestStore.installedEngines(dataDir: dir.path)
    guard !engines.isEmpty else {
        print("（没有已装引擎）")
        return 0
    }

    var failures = 0
    for engine in engines {
        guard let m = ManifestStore.load(dataDir: dir.path, engine: engine) else {
            print("❌ \(engine): manifest 读不出来")
            failures += 1
            continue
        }
        print("\n\(engine)  (\(m.name) v\(m.version))  依赖 \(m.dependencyOrder.count) 个")
        if m.dependencyOrder.isEmpty && engine != "tyrano" {
            print("  ⚠️ 没有依赖（如果这个引擎该有运行时，说明解析漏了）")
        }
        for (name, spec) in m.orderedDependencies {
            let archs = spec.builds.keys.sorted().joined(separator: ",")
            let opt = spec.optional ? " [可选]" : ""
            let keep = spec.keepSingleDir ? "" : " [拍平]"
            print("  ✓ \(name)")
            print("      archs=\(archs)\(opt)\(keep)")
            // 预检：能不能为当前架构选出下载地址
            if EngineInstaller.pickBuild(spec: spec, arch: currentArch()) == nil {
                print("      ⚠️ 当前架构（\(currentArch())）选不出下载地址")
                failures += 1
            }
        }

        // 二进制路径检查：依赖装好但路径找不到等于白装（siglus 落地会多一层子目录）。
        // nwjs 的路径需要版本号（`deps/version/v0.106.1/...`），这里没有 gameArgs，用「扫版本目录取最新」兜住；
        // 真正的启动路径由 `resolveNwjsVersion` 从游戏参数解析，这里只是健康检查。
        let arch = currentArch()
        var version = ""
        if engine == "nwjs" {
            version = NwjsVersion.resolve(dataDir: dir.path, current: nil) ?? ""
        }
        if let binary = BinaryPaths.binary(
            for: engine, dataDir: dir.path, version: version, arch: arch) {
            let exec = FileManager.default.isExecutableFile(atPath: binary)
            print("  二进制: \(exec ? "✅" : "⚠️ 存在但不可执行") \(binary)")
            if !exec { failures += 1 }
        } else {
            // tyrano 复用 nwjs，没自己的二进制；只识别引擎不参与
            if EngineRegistry.find(folder: engine)?.launchable == true && engine != "tyrano" {
                print("  ❌ 找不到二进制（依赖装了但路径不对）")
                failures += 1
            }
        }
    }

    print("")
    if failures == 0 {
        print("✅ 依赖解析全部正常")
    } else {
        print("❌ \(failures) 项有问题")
    }
    return failures == 0 ? 0 : 1
}
