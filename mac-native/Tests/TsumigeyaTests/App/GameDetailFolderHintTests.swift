import AppKit
import Foundation
import SwiftUI
import Testing
import Vision
@testable import TsumigeyaCore
@testable import TsumigeyaApp

@Suite("详情页目录提示走异步扫描结果", .serialized)
@MainActor
struct GameDetailFolderHintTests {
    private func rootDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("detail-hint-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func makeStore(
        _ root: URL, gamePath: String, preferred: String = "zh"
    ) async throws -> (store: AppStore, game: GameRecord) {
        try #require(JSONStore.save(GameMap(games: [
            "1": GameRecord(id: "1", gameTitle: "目录提示作品", gamePath: gamePath, gameEngine: "nwjs")
        ]), to: root.appendingPathComponent("games.json")) == nil)
        let settings: [String: JSONValue] = [
            "preferredLanguage": .string(preferred), "fallbackLanguage": .string("ja"),
            // 提示开关默认关；这组判据验的就是「开了之后该出现什么」。
            "languageSwitchPrompt": .bool(true),
        ]
        try #require(JSONStore.save(settings, to: root.appendingPathComponent("global-settings.json")) == nil)
        let store = AppStore()
        // ⚠️ 临时 store 不接管全局界面语言：`load` 会把「空设置」算成跟随系统并写进
        //    `InterfaceLanguageStore.shared`，让并行跑的界面语言套件按别的语言取表。
        //    预览与快照同理（见 `UISnapshot`）。
        store.ownsInterfaceLanguage = false
        await store.load(dataDirectory: root.path)
        let game = try #require(store.games.first)
        return (store, game)
    }

    private func stop(_ store: AppStore) {
        store.metadata.cancelAll(); store.cancelBatchMeta(); store.stopRunningPoll()
    }

    /// OCR 放到主 actor 之外。
    ///
    /// ⚠️ 这一步必须离开主线程：Vision 是同步重活，主 actor 上跑会饿死**并行**执行的
    ///    其它 `@MainActor` 套件（踩过：批量刮削的 4 秒期限因此假失败）。
    private nonisolated static func recognize(_ image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil else {
            return ""
        }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: " ")
    }

    /// 渲染详情页，等目标文案出现，返回最后一次识别文本。
    ///
    /// ⚠️ 必须等而不是「第一帧非空就返回」：目录事实在 `.task` 里异步算，
    ///    第一帧没有提示本来就是这次改动要的行为。
    /// ⚠️ 窗口要够高：`ScrollView` 不渲染视口外的内容，而「路径 + 目录不存在」在运行时页签里靠下。
    private func waitForText(
        _ view: some View, matching target: String, attempts: Int = 4
    ) async throws -> String {
        _ = NSApplication.shared
        let hosting = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 1080),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        defer { window.close() }

        var recognized = ""
        for attempt in 0..<attempts {
            // 首次多等一点：让 `.task` 的后台扫描落地。
            try await Task.sleep(for: .milliseconds(attempt == 0 ? 700 : 350))
            hosting.layoutSubtreeIfNeeded()
            guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { continue }
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            guard let image = bitmap.cgImage else { continue }
            recognized = await Task.detached(priority: .userInitiated) { Self.recognize(image) }.value
            if recognized.contains(target) { return recognized }
        }
        return recognized
    }

    /// 目录不在 → 「重新定位」提示出现（判据来自 `.task` 的结果，不是绘制期 `fileExists`）。
    @Test("目录不存在时详情页给出重新定位提示")
    func missingFolderHint() async throws {
        let root = try rootDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let prepared = try await makeStore(root, gamePath: root.appendingPathComponent("gone/Game.exe").path)
        defer { stop(prepared.store) }

        // ⚠️ 不碰 `InterfaceLanguageStore.shared`：它是进程级全局状态，
        //    改它会打断并行跑的界面语言套件（曾让 4 个 L10n 断言一起假失败）。
        //    断言词用 `L()` 现场取，和界面渲染走同一套取表逻辑。
        let expected = String(L("游戏目录不存在，请从更多菜单重新定位。").prefix(6))
        let text = try await waitForText(
            GameDetailView(game: prepared.game, initialTab: .runtime).environmentObject(prepared.store),
            matching: expected)
        #expect(text.contains(expected), "未显示重新定位提示：\(text)")
    }

    /// 目录在 → **不出现**「目录不存在」，语言提示按偏好判定出现并列出其它版本。
    ///
    /// ⚠️ 同时钉住两件事：`.task` 的结果被接上（其它版本被列出）、
    ///    以及结果接错时不会把存在的目录报成缺失。
    @Test("目录存在时给出语言版本提示且不报目录缺失")
    func languageHintForNonPreferredVersion() async throws {
        let root = try rootDirectory()
        let gameFolder = root.appendingPathComponent("苍蓝星_EN")
        try FileManager.default.createDirectory(at: gameFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("苍蓝星"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let prepared = try await makeStore(root, gamePath: gameFolder.appendingPathComponent("Game.exe").path)
        defer { stop(prepared.store) }

        let missing = String(L("游戏目录不存在，请从更多菜单重新定位。").prefix(6))
        let text = try await waitForText(
            GameDetailView(game: prepared.game, initialTab: .runtime).environmentObject(prepared.store),
            matching: "苍蓝星")
        #expect(text.contains("苍蓝星"), "未列出同作品的其它语言版本：\(text)")
        #expect(!text.contains(missing), "目录存在却报了缺失：\(text)")
    }
}
