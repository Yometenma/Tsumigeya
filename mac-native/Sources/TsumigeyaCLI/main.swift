// 真实数据、引擎安装与启动的命令行验收入口；命令列表见下方 switch。
import Foundation
import TsumigeyaCore

func main() {
    let args = CommandLine.arguments.dropFirst()
    let cmd = args.first ?? "selftest"

    switch cmd {
    case "scan-games":
        guard let path = args.dropFirst().first else { print("用法：scan-games <目录>"); exit(2) }
        exit(runLibraryScan(path: path) == 0 ? 0 : 1)
    case "relocate-probe":
        let rest = Array(args.dropFirst())
        guard rest.count == 2 else { print("用法：relocate-probe <编号> <新目录>"); exit(2) }
        exit(runRelocationProbe(id: rest[0], folder: rest[1]) == 0 ? 0 : 1)
    case "assist":
        exit(runAssistCommand(Array(args.dropFirst())))
    case "offline":
        exit(runOfflineCommand(Array(args.dropFirst())))
    case "metadata-page", "metadata-ai", "metadata-search":
        guard let input = args.dropFirst().first else { print("用法：\(cmd) <公开页面地址或游戏名>"); exit(2) }
        let box = ExitCodeBox(); let sem = DispatchSemaphore(value: 0)
        Task { box.value = Int32(await runExternalMetadata(command: cmd, input: input)); sem.signal() }
        sem.wait(); exit(box.value)
    case "data-dir":
        printDataDir()
    case "list-games":
        printGames()
    case "roundtrip-games":
        roundtripGames()
    case "detect":
        var f = 0
        f += runDetectCheck()
        f += runInstalledCheck()
        exit(f == 0 ? 0 : 1)
    case "deps":
        exit(runDependencyCheck() == 0 ? 0 : 1)
    case "saves":
        exit(runSaveCheck() == 0 ? 0 : 1)
    case "meta-probe":
        let dir = args.count > 1 ? args[args.index(args.startIndex, offsetBy: 1)] : "/tmp/meta-probe"
        exit(runMetaProbe(dataDir: dir) == 0 ? 0 : 1)
    case "rj-probe":
        exit(runRjProbe(paths: Array(args.dropFirst())) == 0 ? 0 : 1)
    case "search-probe":
        let path = args.count > 1 ? args[args.index(args.startIndex, offsetBy: 1)] : "/tmp/srch.html"
        exit(runSearchProbe(htmlPath: path) == 0 ? 0 : 1)
    case "dlsite-search":
        let keyword = args.dropFirst().first ?? "Karryn"
        let category = args.dropFirst(2).first
        let sem = DispatchSemaphore(value: 0)
        let box = ExitCodeBox()
        Task {
            box.value = Int32(await runDlsiteSearch(keyword: keyword, category: category))
            sem.signal()
        }
        sem.wait()
        exit(box.value)
    case "dlsite-fetch":
        // dlsite-fetch <RJ> [category]：真实抓取（验限速与缓存）
        let rj = args.count > 1 ? args[args.index(args.startIndex, offsetBy: 1)] : "RJ294126"
        let cat = args.count > 2 ? args[args.index(args.startIndex, offsetBy: 2)] : "maniax"
        // main.swift 顶层不能 await；用锁盒 + semaphore 把异步转同步。
        let sem = DispatchSemaphore(value: 0)
        let box = ExitCodeBox()
        Task {
            box.value = Int32(await runDlsiteFetch(rj: rj, category: cat, language: args.dropFirst(3).first.flatMap(MetadataLanguage.init(rawValue:))))
            sem.signal()
        }
        sem.wait()
        exit(box.value)
    case "dlsite-probe":
        // dlsite-probe <html文件>：用真实页面验证 DLsite 解析器
        let path = args.count > 1
            ? args[args.index(args.startIndex, offsetBy: 1)]
            : "/tmp/dl.html"
        exit(runDlsiteProbe(htmlPath: path) == 0 ? 0 : 1)
    case "zip-probe":
        // zip-probe <目录>：生成一个测试 zip（给外部工具验证用）
        let out = args.count > 1
            ? args[args.index(args.startIndex, offsetBy: 1)]
            : FileManager.default.temporaryDirectory.path
        exit(runZipProbe(to: out) == 0 ? 0 : 1)
    case "install":
        // install <引擎> [--dry-run]
        let rest = Array(args.dropFirst())
        let engineArg = rest.first { !$0.hasPrefix("--") }
        let dryRun = rest.contains("--dry-run")
        exit(runInstall(engine: engineArg, dryRun: dryRun) == 0 ? 0 : 1)
    case "plan":
        exit(runLaunchPlanPreview() == 0 ? 0 : 1)
    case "launch":
        // launch [id]：不给 id 就是全部
        let target = args.count > 1 ? args[args.index(args.startIndex, offsetBy: 1)] : nil
        exit(runLaunchVerify(gameId: target) == 0 ? 0 : 1)
    case "selftest":
        var failures = 0
        failures += printDataDir()
        failures += printGames()
        failures += roundtripGames()
        failures += runDetectCheck()
        failures += runInstalledCheck()
        print("")
        if failures == 0 {
            print("✅ 全部自检通过")
        } else {
            print("❌ 自检有 \(failures) 项失败")
            exit(1)
        }
    default:
        print("未知命令：\(cmd)")
        print("可用：data-dir / list-games / roundtrip-games / detect / deps / plan / launch / scan-games / relocate-probe / assist / saves / install / metadata-page / metadata-search / metadata-ai / meta-probe / selftest")
        exit(2)
    }
}

// MARK: - 数据目录

@discardableResult
func printDataDir() -> Int {
    let dir = DataDir.resolve()
    print("=== 数据目录 ===")
    print("路径    : \(dir.path)")
    print("来源    : \(dir.source.rawValue)")
    if let warning = dir.warning {
        print("⚠️ 降级  : 请求 \(warning.requested) → 实际 \(warning.switchedTo) (\(warning.code))")
        return 1
    }
    print("✅ 无降级")
    return 0
}

// MARK: - 列出游戏

@discardableResult
func printGames() -> Int {
    let dir = DataDir.resolve()
    let url = URL(fileURLWithPath: dir.path).appendingPathComponent("games.json")

    print("")
    print("=== 游戏列表 ===")
    print("文件    : \(url.path)")

    switch JSONStore.load(GameMap.self, from: url) {
    case .missing:
        print("（没有 games.json —— 首次运行会是这样，正常）")
        return 0

    case .corrupt(let failure):
        print("❌ 读不出：\(failure.reason)")
        if let backup = failure.backupPath {
            print("   已改名保留：\(backup)")
        }
        return 1

    case .loaded(let map):
        let ordered = map.ordered
        print("共 \(ordered.count) 个游戏：")
        for g in ordered {
            let unknown = g.unknownFields.isEmpty ? "" : "  [未知字段 \(g.unknownFields.keys.sorted().joined(separator: ", "))]"
            print("  \(g.id.padding(toLength: 2, withPad: " ", startingAt: 0))  \(g.gameEngine.padding(toLength: 7, withPad: " ", startingAt: 0))  \(g.gameTitle)\(unknown)")
            print("      \(g.gamePath)")
        }
        return 0
    }
}

// MARK: - 往返测试

@discardableResult
func roundtripGames() -> Int {
    let dir = DataDir.resolve()
    let src = URL(fileURLWithPath: dir.path).appendingPathComponent("games.json")

    print("")
    print("=== 往返（读 → 写 → 再读）===")

    guard case .loaded(let original) = JSONStore.load(GameMap.self, from: src) else {
        print("（没有可读的 games.json，跳过）")
        return 0
    }

    // 写到临时目录。验证只写临时副本，避免改动用户的真实游戏库。
    let tmpDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("tsmg-roundtrip-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let tmpFile = tmpDir.appendingPathComponent("games.json")

    if let err = JSONStore.save(original, to: tmpFile) {
        print("❌ 写入失败：\(err)")
        return 1
    }

    guard case .loaded(let reparsed) = JSONStore.load(GameMap.self, from: tmpFile) else {
        print("❌ 写回的文件读不出来")
        return 1
    }

    // 逐条比对：id、标题、路径、引擎、未知字段
    var mismatches = 0
    if original.games.count != reparsed.games.count {
        print("❌ 条数变了：\(original.games.count) → \(reparsed.games.count)")
        mismatches += 1
    }
    for (id, a) in original.games {
        guard let b = reparsed.games[id] else {
            print("❌ 丢了游戏 id=\(id)")
            mismatches += 1
            continue
        }
        if a.gameTitle != b.gameTitle
            || a.gamePath != b.gamePath
            || a.gameEngine != b.gameEngine
            || a.gameArgs != b.gameArgs
            || a.unknownFields != b.unknownFields {
            print("❌ id=\(id) 字段不一致")
            mismatches += 1
        }
    }

    print(mismatches == 0
          ? "✅ 往返无损：\(original.games.count) 个游戏、字段全部一致"
          : "❌ 往返有 \(mismatches) 处不一致")
    return mismatches == 0 ? 0 : 1
}

main()


/// 跨并发域传退出码。
final class ExitCodeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Int32 = 1
    var value: Int32 {
        get { lock.lock(); defer { lock.unlock() }; return _value }
        set { lock.lock(); defer { lock.unlock() }; _value = newValue }
    }
}
