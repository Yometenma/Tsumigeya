// 编辑页与作品信息展示的判据：按钮语义、参数名翻译、抓取时间格式化、诊断文案的导航名。
// 这几处都是「看不出来但会误导」的地方，光靠截图核对不可靠。
import Foundation
import ImageIO
import SwiftUI
import Vision
import Testing
@testable import TsumigeyaApp
@testable import TsumigeyaCore

@Suite("编辑页与作品信息展示")
@MainActor
struct EditFormPresentationTests {

    @Test("左上角按钮按是否有未保存改动切换文案")
    func dismissTitleFollowsDirtyState() {
        #expect(GameEditView.dismissTitle(isDirty: false) == "关闭")
        #expect(GameEditView.dismissTitle(isDirty: true) == "取消")
    }

    @Test("抓取时间按界面 locale 格式化，解析失败回退原字符串")
    func fetchTimeFormattedPerLocale() {
        let raw = "2026-11-30T12:34:56Z"
        let zh = MetadataTimestamp.display(raw, locale: Locale(identifier: "zh-Hans"))
        #expect(!zh.contains("T"))
        #expect(zh.contains("2026"))
        #expect(MetadataTimestamp.display(raw, locale: Locale(identifier: "en")) != raw)
        // 带毫秒的写法也要认（部分服务端返回的就是这种）。
        #expect(!MetadataTimestamp.display("2026-11-30T12:34:56.789Z", locale: Locale(identifier: "en")).contains("T"))
        // 旧数据或手改过的值原样显示，不能变成空白。
        #expect(MetadataTimestamp.display("2026 年某天", locale: Locale(identifier: "en")) == "2026 年某天")
        #expect(MetadataTimestamp.display("", locale: Locale(identifier: "en")) == "")
    }

    @Test("详情页参数名走翻译层，不直接露英文键名")
    func detailArgsUseTranslatedLabels() throws {
        // 与详情页同一个调用方式：翻译表命中时绝不显示裸 key 或英文 label。
        let label = EngineArgsLabels.label(
            engine: "mkxpz", key: "rgssVersion", manifestLabel: "RGSS Version")
        #expect(label == "RGSS 版本")
        #expect(label != "rgssVersion")
        #expect(label != "RGSS Version")
    }
}

@Suite("详情页引擎参数表渲染")
@MainActor
struct DetailEngineArgsRenderingTests {

    /// 参数表在详情页折叠线以下，只能靠渲染后的实际像素判断。
    /// 判据是「屏幕上有中文参数名、没有裸 key」—— 只断言翻译函数会被界面漏掉这一层。
    @Test("参数表显示中文参数名而不是裸 key")
    func sectionRendersTranslatedNames() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("detail-args-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let gameFolder = directory.appendingPathComponent("game")
        try FileManager.default.createDirectory(at: gameFolder, withIntermediateDirectories: true)
        let game = GameRecord(
            id: "1", gameTitle: "参数表渲染测试",
            gamePath: gameFolder.appendingPathComponent("Game.exe").path,
            gameEngine: "mkxpz",
            gameArgs: ["fullscreen": .bool(true), "vsync": .bool(false)])
        try #require(JSONStore.save(GameMap(games: [game.id: game]),
                                    to: directory.appendingPathComponent("games.json")) == nil)
        let store = AppStore()
        // 测试自带 store 不拥有界面语言：否则并行跑时会改进程级的共享语言状态。
        store.ownsInterfaceLanguage = false
        await store.load(dataDirectory: directory.path)

        _ = NSApplication.shared
        let view = GameDetailView(game: game, initialTab: .runtime)
            .environment(store)
            .environment(\.locale, Locale(identifier: "zh-Hans"))
        let hosting = NSHostingView(rootView: view.frame(width: 900, height: 1200)
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(
            contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 1200),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        defer { window.close() }

        try await Task.sleep(for: .milliseconds(400))
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        // 传 PNG 字节而不是 CGImage：跨并发域只带 Sendable 的 Data，后台再解码。
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        // 文字识别是重活，放后台跑：留在主 actor 上会把整轮测试串成一段阻塞。
        let text = try await Task.detached(priority: .utility) { () -> String in
            let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            return (request.results ?? [])
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: " ")
                .replacingOccurrences(of: " ", with: "")
        }.value

        #expect(text.contains("全屏启动"), "参数表没渲染出中文参数名：\(text)")
        #expect(text.contains("垂直同步"), "参数表没渲染出中文参数名：\(text)")
        #expect(!text.contains("fullscreen"), "参数表仍在显示裸 key：\(text)")
        #expect(!text.contains("vsync"), "参数表仍在显示裸 key：\(text)")
    }
}

@Suite("诊断文案的导航名")
struct DiagnosticNavigationNameTests {

    /// 引擎缺失时给出的处理方向必须指向当前的「引擎管理」页，不能停留在旧导航名「运行时」页。
    @Test("引擎缺失的处理方向指向引擎管理页")
    func actionPointsToEngineManagement() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("diag-nav-" + UUID().uuidString)
        let game = GameRecord(id: "1", gameTitle: "测试",
                              gamePath: folder.appendingPathComponent("Game.exe").path,
                              gameEngine: "kirikiri")
        let result = LaunchDiagnostics.inspect(
            game: game, dataDir: "/data", arch: "arm64",
            fileExists: { _ in false }, isExecutable: { _ in true }, listDir: { _ in [] })
        let action = try #require(
            result.items.first { $0.id == "runtime-binary" && $0.level == .blocking }?.action)
        #expect(action.contains("引擎管理"))
        #expect(!action.contains("运行时"))
    }
}

@Suite("弹窗深色模式渲染")
@MainActor
struct IntakeSheetAppearanceTests {

    /// 深色外观下按钮标题若被硬编码成黑色，就和按钮底色糊在一起。
    ///
    /// 判据取按钮文字区域的平均亮度：`.bordered` / `.borderedProminent` 在深色模式下
    /// 应当给出浅色文字（亮度高）。硬编码 `.black` 会把这块压暗。
    @Test("批入库弹窗底部按钮文字在深色模式下是浅色", arguments: ["batch", "relocate"])
    func sheetButtonsStayLegibleInDarkMode(surface: String) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheet-appearance-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let gameFolder = directory.appendingPathComponent("game")
        try FileManager.default.createDirectory(at: gameFolder, withIntermediateDirectories: true)
        let game = GameRecord(
            id: "1", gameTitle: "弹窗外观测试",
            gamePath: gameFolder.appendingPathComponent("Game.exe").path,
            gameEngine: "nwjs")
        try #require(JSONStore.save(GameMap(games: [game.id: game]),
                                    to: directory.appendingPathComponent("games.json")) == nil)
        let store = AppStore()
        // 测试自带 store 不拥有界面语言：否则并行跑时会改进程级的共享语言状态。
        store.ownsInterfaceLanguage = false
        await store.load(dataDirectory: directory.path)

        let size: CGSize = surface == "batch"
            ? CGSize(width: 780, height: 590)
            : CGSize(width: 600, height: 410)
        let view: AnyView = surface == "batch"
            ? AnyView(BatchImportView().environment(store).environment(\.locale, Locale(identifier: "zh-Hans")))
            : AnyView(RelocateGameView(game: game).environment(store).environment(\.locale, Locale(identifier: "zh-Hans")))

        _ = NSApplication.shared
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        let window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -10000, y: -10000), size: size),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        window.orderFrontRegardless()
        defer { window.close() }

        try await Task.sleep(for: .milliseconds(400))
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)

        // 底部操作区：按钮留在最下沿，取底部 70pt 的范围。
        let barHeight = 70
        let width = Int(bitmap.pixelsWide)
        let height = Int(bitmap.pixelsHigh)
        var brightest = 0.0
        for y in stride(from: height - barHeight, to: height - 4, by: 2) {
            for x in stride(from: 4, to: width - 4, by: 2) {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let luma = 0.2126 * color.redComponent
                    + 0.7152 * color.greenComponent
                    + 0.0722 * color.blueComponent
                brightest = max(brightest, luma)
            }
        }
        #expect(brightest > 0.75,
                "\(surface) 弹窗底部按钮区最亮只有 \(brightest)，深色模式下按钮文字不可读")
    }
}
