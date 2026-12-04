// UI 快照工具：把界面渲染成 PNG，供无人值守的构建机验收布局。
// 必须真开一个 NSWindow 再取像素：`ImageRenderer` 渲染不了 `NavigationSplitView` / `ScrollView` / `List`
// 这类需要窗口上下文的容器，只做离屏 SwiftUI 布局，失败时返回占位图而不是 nil，所以「拿不到图」判不出来。
// 它只能证明视图树建起来了、布局有内容、没有严重错位；观感仍取决于人，不替代人工验收。
import SwiftUI
import AppKit
import TsumigeyaCore

enum UISnapshot {

    /// 渲染一组界面到指定目录。
    @MainActor
    static func render(to directory: String, darkMode: Bool = true) async -> Int {

        let fm = FileManager.default
        do {
            try fm.createDirectory(atPath: directory, withIntermediateDirectories: true)
        } catch {
            print("❌ 建目录失败：\(error.localizedDescription)")
            return 1
        }

        // 真实数据（渲染用户真的会看到的界面）
        let store = AppStore()
        await store.load()

        print("数据目录: \(store.dataDir)")
        print("游戏数  : \(store.games.count)")
        for g in store.groups {
            print("  分组「\(g.title)」: \(g.games.count) 个")
        }
        print("")

        // 强制外观：渲染出来的图要反映用户实际的暗色模式，不设则跟随系统，SSH 会话下可能是亮色。
        let appearance = NSAppearance(named: darkMode ? .darkAqua : .aqua)

        var failures = 0

        failures += captureWindow(
            RootViewRepresentable(store: store),
            size: CGSize(width: 1280, height: 800),
            name: "01-library",
            dir: directory, appearance: appearance)

        failures += captureWindow(
            RootViewRepresentable(store: store, selectFirst: false),
            size: CGSize(width: 1280, height: 800),
            name: "02-library-no-selection",
            dir: directory, appearance: appearance)

        // 引擎页必须单独渲染（此前它是空白侧边栏）。渲染前必须刷新引擎状态表：`engineEntries` 是懒加载的，
        // store 刚建时为空 → List 空 → 页面纯色。
        store.refreshEngineEntries()
        print("引擎条目数: \(store.engineEntries.count)")
        for e in store.engineEntries {
            print("  \(e.definition.name.padding(toLength: 12, withPad: " ", startingAt: 0))"
                  + "\(e.installed ? "已装" : "未装")"
                  + (e.warning.map { w in
                      switch w {
                      case .unverified: return "  [未验证]"
                      case .unverifiedLaunchOnly: return "  [启动未验证]"
                      case .upstreamGate: return "  [上游限制]"
                      }
                  } ?? ""))
        }
        failures += captureWindow(
            EnginesPageRepresentable(store: store),
            size: CGSize(width: 1000, height: 800),
            name: "03-engines",
            dir: directory, appearance: appearance)

        store.searchText = "__tsumigeya_no_matching_game__"
        failures += captureWindow(
            RootViewRepresentable(store: store, selectFirst: false),
            size: CGSize(width: 1280, height: 800),
            name: "07-library-no-results",
            dir: directory, appearance: appearance)
        store.searchText = ""

        // 渲染有封面的那个游戏：优先挑有 DLsite 元数据的。
        let detailGame = store.games.first { game in
            store.meta(for: game.id)?.work.coverUrl != nil
        } ?? store.games.first
        if let detailGame {
            failures += captureWindow(
                GameDetailRepresentable(game: detailGame, store: store),
                size: CGSize(width: 900, height: 760),
                name: "04-detail-\(detailGame.id)",
                dir: directory, appearance: appearance)
        }

        // 设置页也要渲染：它是「分组漏项」这类问题的可视化检查入口。
        store.loadSettings()
        print("设置项数: \(store.settings.count)  分组数: \(SettingsGroups.groups.count)")
        for g in SettingsGroups.groups {
            print("  分组「\(g.id.title)」: \(g.keys.count) 项")
        }
        failures += captureWindow(
            SettingsPageRepresentable(store: store),
            size: CGSize(width: 900, height: 900),
            name: "05-settings",
            dir: directory, appearance: appearance)

        // 编辑页：参数表单最容易「某项静默消失」。挑 `gameArgs` 项最多的游戏来渲染（nwjs 只有 1 项，看不出效果），
        // 并优先挑「既有元数据、参数又多」的，这样能同时验到元数据编辑字段与引擎参数。
        let richestGame = store.games.max { a, b in
            let aMeta = store.meta(for: a.id) != nil ? 1 : 0
            let bMeta = store.meta(for: b.id) != nil ? 1 : 0
            if aMeta != bMeta { return aMeta < bMeta }
            return (store.manifest(for: a.gameEngine)?.gameArgs.count ?? 0)
                < (store.manifest(for: b.gameEngine)?.gameArgs.count ?? 0)
        }
        if let first = richestGame {
            let m = store.manifest(for: first.gameEngine)
            print("编辑页引擎参数: \(m?.orderedGameArgs.count ?? 0) 项"
                  + "（游戏 \(first.gameTitle)，引擎 \(first.gameEngine)）")
            if let m {
                for (name, def) in m.orderedGameArgs {
                    let versions = store.availableVersions(for: def, engine: first.gameEngine)
                    let ctrl = EngineArgs.control(
                        for: def, engine: first.gameEngine, key: name,
                        availableVersions: versions)
                    print("  \(name.padding(toLength: 16, withPad: " ", startingAt: 0))"
                          + "type=\(def.type ?? "-")  ctrl=\(ctrl)")
                }
            }
            // 同时检查 nwjs 的版本列表（编辑页最容易空白的地方）。
            let nwjsVersions = NwjsVersion.availableVersions(dataDir: store.dataDir)
            print("nwjs 可选版本: \(nwjsVersions)")

            failures += captureWindow(
                GameEditRepresentable(game: first, store: store),
                size: CGSize(width: 1000, height: 900),
                name: "06-edit",
                dir: directory, appearance: appearance)
        }

        // 入库、存档等预览使用临时数据副本，不能为验 UI 改写正式游戏库。
        let previewDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-ui-preview-" + UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: previewDirectory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: previewDirectory) }
            for name in ["games.json", "library-meta.json", "global-settings.json"] {
                let source = URL(fileURLWithPath: store.dataDir).appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: source.path) {
                    try FileManager.default.copyItem(at: source, to: previewDirectory.appendingPathComponent(name))
                }
            }
            let previewStore = AppStore()
            previewStore.ownsInterfaceLanguage = false
            await previewStore.load(dataDirectory: previewDirectory.path)
            if let game = store.games.first {
                for (tab, name) in [(GameDetailView.DetailTab.saves, "09-detail-saves"),
                                    (.runtime, "10-detail-runtime")] {
                    failures += captureWindow(
                        GameDetailView(game: game, initialTab: tab).environment(store),
                        size: CGSize(width: 720, height: 680), name: name,
                        dir: directory, appearance: appearance)
                }
            }
            if let mkxpzGame = store.games.first(where: { $0.gameEngine == "mkxpz" }) {
                failures += captureWindow(
                    GameDetailView(game: mkxpzGame, initialTab: .runtime).environment(store),
                    size: CGSize(width: 720, height: 760), name: "10-detail-runtime-mkxpz",
                    dir: directory, appearance: appearance)
            }
            // 手动指定存档目录的关键状态：未知、空目录与已有存档列表。
            let savePreviewRoot = previewDirectory.appendingPathComponent("manual-save")
            try FileManager.default.createDirectory(at: savePreviewRoot, withIntermediateDirectories: true)
            let populatedSaveRoot = previewDirectory.appendingPathComponent("populated-save")
            try FileManager.default.createDirectory(at: populatedSaveRoot, withIntermediateDirectories: true)
            for (name, bytes) in [("file0.rpgsave", 1240), ("file1.rpgsave", 8420), ("file2.rpgsave", 9150), ("config.rpgsave", 280), ("global.rpgsave", 640)] {
                try Data(repeating: 0x41, count: bytes).write(to: populatedSaveRoot.appendingPathComponent(name))
            }
            let unknownSaveGame = GameRecord(
                id: "__save-preview__", gameTitle: "存档位置未知示例",
                gamePath: previewDirectory.appendingPathComponent("Game.exe").path,
                gameEngine: "tyrano", gameArgs: [:])
            let populatedSaveGameSeed = GameRecord(
                id: "__save-populated__", gameTitle: "存档列表预览示例",
                gamePath: previewDirectory.appendingPathComponent("Game.exe").path,
                gameEngine: "nwjs", gameArgs: [:])
            // 存档会话校验当前库记录，预览也必须使用已登记的独立测试库。
            let saveData = previewDirectory.appendingPathComponent("save-state")
            try FileManager.default.createDirectory(at: saveData, withIntermediateDirectories: true)
            try JSONStore.defaultEncoder.encode(GameMap(games: [
                unknownSaveGame.id: unknownSaveGame,
                populatedSaveGameSeed.id: populatedSaveGameSeed,
            ]))
                .write(to: saveData.appendingPathComponent("games.json"), options: .atomic)
            let saveStore = AppStore()
            saveStore.ownsInterfaceLanguage = false
            await saveStore.load(dataDirectory: saveData.path)
            failures += captureWindow(
                SaveSection(game: unknownSaveGame).environment(saveStore)
                    .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(Color.tsumigeyaCanvas),
                size: CGSize(width: 680, height: 470), name: "22-save-unknown",
                dir: directory, appearance: appearance)

            guard saveStore.setSaveDirectoryOverride(gameId: populatedSaveGameSeed.id, path: populatedSaveRoot.path),
                  let populatedSaveGame = saveStore.game(id: populatedSaveGameSeed.id) else {
                throw CocoaError(.fileWriteUnknown)
            }
            failures += captureWindow(
                SaveSection(game: populatedSaveGame).environment(saveStore)
                    .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(Color.tsumigeyaCanvas),
                size: CGSize(width: 680, height: 700), name: "23-save-populated",
                dir: directory, appearance: appearance)

            guard saveStore.setSaveDirectoryOverride(gameId: unknownSaveGame.id, path: savePreviewRoot.path),
                  let manualSaveGame = saveStore.game(id: unknownSaveGame.id) else {
                throw CocoaError(.fileWriteUnknown)
            }
            failures += captureWindow(
                SaveSection(game: manualSaveGame).environment(saveStore)
                    .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(Color.tsumigeyaCanvas),
                size: CGSize(width: 680, height: 520), name: "23-save-manual-directory",
                dir: directory, appearance: appearance)

            if var game = store.games.first {
                game.gameTitle = "超长标题布局验收：遠い星の物語・異世界の冒険と約束の記憶 — 完全版 "
                    + "追加章节与多语言游戏名称的显示检查"
                failures += captureWindow(
                    GameDetailView(game: game, onEdit: {}, onManageEngines: {}, initialTab: .runtime)
                        .environment(store),
                    size: CGSize(width: 480, height: 500), name: "14-detail-long-title",
                    dir: directory, appearance: appearance)
            }
            failures += captureWindow(
                RootView(selection: nil, loadsOnAppear: false)
                    .environment(previewStore),
                size: CGSize(width: 900, height: 620), name: "11-library-minimum",
                dir: directory, appearance: appearance)
            failures += captureWindow(
                RootView(selection: nil, loadsOnAppear: false)
                    .environment(previewStore),
                size: CGSize(width: 1180, height: 780), name: "12-library-light",
                dir: directory, appearance: NSAppearance(named: .aqua))
            if let firstGame = previewStore.games.first {
                _ = previewStore.assistanceSession(for: firstGame)
                failures += captureWindow(
                    TranslationToolWindow(gameID: firstGame.id)
                        .environment(previewStore),
                    size: CGSize(width: 600, height: 780), name: "24-translation-window",
                    dir: directory, appearance: appearance)
                failures += captureWindow(
                    TrainerToolWindow(gameID: firstGame.id)
                        .environment(previewStore),
                    size: CGSize(width: 580, height: 700), name: "25-trainer-window",
                    dir: directory, appearance: appearance)
                failures += captureWindow(
                    TranslationToolWindow(gameID: firstGame.id)
                        .environment(previewStore),
                    size: CGSize(width: 600, height: 780), name: "24-translation-window-light",
                    dir: directory, appearance: NSAppearance(named: .aqua))
                failures += captureWindow(
                    TrainerToolWindow(gameID: firstGame.id)
                        .environment(previewStore),
                    size: CGSize(width: 580, height: 700), name: "25-trainer-window-light",
                    dir: directory, appearance: NSAppearance(named: .aqua))
            }
            let intakeCandidates = [
                LibraryIntake.Candidate(folder: "/示例游戏/很长的目录名称与中文路径/魔女的故事 完整版", title: "魔女的故事 完整版", engine: "kirikiri"),
                LibraryIntake.Candidate(folder: "/示例游戏/另一部游戏", title: "另一部游戏", engine: "wine", entryPath: "/示例游戏/另一部游戏/启动.exe")
            ]
            failures += captureWindow(
                BatchImportView(previewCandidates: intakeCandidates).environment(previewStore),
                size: CGSize(width: 780, height: 590), name: "19-batch-import",
                dir: directory, appearance: appearance)
            if let game = previewStore.games.first {
                failures += captureWindow(
                    RelocateGameView(game: game).environment(previewStore),
                    size: CGSize(width: 600, height: 410), name: "20-relocate-game",
                    dir: directory, appearance: appearance)
            }
            if let game = previewStore.games.first {
                failures += captureWindow(
                    LaunchDiagnosticsView(game: game).environment(previewStore),
                    size: CGSize(width: 720, height: 590), name: "22-launch-diagnostics",
                    dir: directory, appearance: appearance)
            }
            for group in SettingsGroups.groups where group.id != .general {
                failures += captureWindow(
                    SettingsPage(initialGroup: group.id).environment(store),
                    size: CGSize(width: 900, height: 650), name: "13-settings-" + group.id.rawValue,
                    dir: directory, appearance: appearance)
            }
        } catch {
            print("❌ 无法创建 UI 验收数据副本：\(error)")
            failures += 1
        }

        print("")
        if failures == 0 {
            print("✅ 全部渲染成功 → \(directory)")
        } else {
            print("❌ \(failures) 张渲染失败")
        }
        return failures
    }

    // MARK: - 真窗口截图

    /// 把 SwiftUI 视图塞进真实的 NSWindow，等布局完成再取像素：只有真窗口才有完整的布局上下文。
    @MainActor
    private static func captureWindow<V: View>(
        _ view: V, size: CGSize, name: String, dir: String,
        appearance: NSAppearance?
    ) -> Int {
        // 界面语言和真实窗口一致：`Text("…")` 按环境 locale 取 en/ja 表，快照才能验译文。
        let hosting = NSHostingView(rootView:
            view.environment(\.locale, InterfaceLanguageStore.shared.resolved.locale)
        )
        hosting.frame = CGRect(origin: .zero, size: size)

        // 完整布局需要真实窗口；负坐标只用于尽量避开显示区域，不能保证不闪窗。
        // 因此只由显式 --snapshot 验收入口调用，不能附带在日常编译中。
        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -3000, y: -3000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = hosting
        if let appearance { window.appearance = appearance }
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()

        // 等布局跑完（RunLoop 转两圈 + 给一点时间给 SwiftUI 的 diff）
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.15))
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.15))

        // 这里只等待布局和文本稳定；网络图片、材质与真实交互仍需在正常窗口验收。
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.3))
        hosting.layoutSubtreeIfNeeded()

        // 取像素
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            print("❌ \(name): 无法创建 bitmap")
            window.orderOut(nil)
            return 1
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)

        guard let png = rep.representation(using: .png, properties: [:]) else {
            print("❌ \(name): 转 PNG 失败")
            window.orderOut(nil)
            return 1
        }

        // 自检不能只看「写成功了」：`ImageRenderer` 的教训是失败也返回一张图。这里要检查图里有没有
        // 非背景色的像素，纯色图说明布局没跑。
        let isBlank = checkBlank(rep)
        if isBlank {
            print("❌ \(name): 渲染结果是纯色（布局没跑起来）")
            _ = try? png.write(to: URL(fileURLWithPath:
                (dir as NSString).appendingPathComponent("\(name)-BLANK.png")))
            window.orderOut(nil)
            return 1
        }

        let path = (dir as NSString).appendingPathComponent("\(name).png")
        do {
            try png.write(to: URL(fileURLWithPath: path))
            print("✅ \(name).png  (\(png.count) 字节)")
            window.orderOut(nil)
            return 0
        } catch {
            print("❌ \(name): 写文件失败 \(error.localizedDescription)")
            window.orderOut(nil)
            return 1
        }
    }

    /// 检查位图是否「纯色」（= 布局没跑）：采样若干点，全部同色即判空白。
    /// 阈值不能松：`0.06` 时设置页那张全白图会被抗锯齿文字边缘的微小色差判成「有内容」。
    /// 现在是 `0.02`（约 5 个灰阶），并要求至少 3 个明显不同的点。
    static func checkBlank(_ rep: NSBitmapImageRep) -> Bool {
        let w = rep.pixelsWide, h = rep.pixelsHigh
        guard w > 4, h > 4 else { return true }

        var first: NSColor?
        var distinct = 0
        // 空状态只有中央几行文字，12×12 网格会完全错过；覆盖全图的密集网格避免假阴性。
        for yi in stride(from: 0, to: h, by: max(1, h / 64)) {
            for xi in stride(from: 0, to: w, by: max(1, w / 64)) {
                guard let color = rep.colorAt(x: xi, y: yi) else { continue }
                let rgb = color.usingColorSpace(.deviceRGB) ?? color
                if let f = first {
                    let dr = abs(rgb.redComponent - f.redComponent)
                    let dg = abs(rgb.greenComponent - f.greenComponent)
                    let db = abs(rgb.blueComponent - f.blueComponent)
                    if dr + dg + db > 0.02 { distinct += 1 }
                } else {
                    first = rgb
                }
            }
        }
        // 至少 3 个明显不同的采样点才算「有内容」
        return distinct < 3
    }
}

// MARK: - 渲染用的包装视图

/// 快照直接使用生产视图，避免另写一套界面而漏验真实布局。
struct RootViewRepresentable: View {
    let store: AppStore
    var selectFirst: Bool = true

    var body: some View {
        RootView(selection: selectFirst ? store.games.first?.id : nil, loadsOnAppear: false)
            .environment(store)
            .frame(width: 1280, height: 800)
    }
}

/// 引擎页的渲染包装（直接就是 EnginesPage，它已经自包含）。
struct EnginesPageRepresentable: View {
    let store: AppStore

    var body: some View {
        RootView(loadsOnAppear: false, initialPage: .engines)
            .environment(store)
            .frame(width: 1000, height: 800)
    }
}

/// 设置页的渲染包装。
struct SettingsPageRepresentable: View {
    let store: AppStore

    var body: some View {
        RootView(loadsOnAppear: false, initialPage: .settings)
            .environment(store)
            .frame(width: 900, height: 900)
    }
}

/// 编辑页的渲染包装。
struct GameEditRepresentable: View {
    let game: GameRecord
    let store: AppStore

    var body: some View {
        GameEditView(game: game)
            .environment(store)
            .frame(width: 1000, height: 900)
    }
}

struct GameDetailRepresentable: View {
    let game: GameRecord
    let store: AppStore

    var body: some View {
        GameDetailView(game: game)
            .environment(store)
            .frame(width: 900, height: 760)
    }
}
