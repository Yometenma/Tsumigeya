import AppKit
import Foundation
import SwiftUI
import Testing
import Vision
@testable import TsumigeyaApp
@testable import TsumigeyaCore

@Suite("应用设置读写", .serialized)
@MainActor
struct AppSettingsTests {
    private func directory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-app-settings-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("修改设置后新实例读回用户选择，嵌套未知字段原样保留")
    func changesSurviveRestartWithoutLosingUnknownFields() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("global-settings.json")
        let extensionValue = JSONValue.object([
            "enabled": .bool(false), "options": .array([.string("保留"), .int(3)])
        ])
        let original: [String: JSONValue] = [
            "appearance": .string("system"), "deletionConfirmation": .bool(true),
            "darkTheme": .bool(false), "future": extensionValue
        ]
        try #require(JSONStore.save(original, to: url) == nil)
        let store = AppStore()
        await store.load(dataDirectory: dir.path)
        #expect(store.settingBool(.deletionConfirmation))
        store.setSetting(.deletionConfirmation, .bool(false))
        #expect(store.operationError == nil)
        #expect(!store.settingBool(.deletionConfirmation))
        var expected = original
        expected["deletionConfirmation"] = .bool(false)
        #expect(JSONStore.load([String: JSONValue].self, from: url).value == expected)

        let restarted = AppStore()
        await restarted.load(dataDirectory: dir.path)
        #expect(!restarted.settingBool(.deletionConfirmation))
        #expect(restarted.settings == expected)
    }

    @Test("缺失与损坏设置通过真实加载回落默认值，损坏原件不改写")
    func missingAndCorruptSettingsUseDefaults() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("global-settings.json")
        let store = AppStore()
        await store.load(dataDirectory: dir.path)
        #expect(store.settingBool(.deletionConfirmation))
        #expect(store.settingString(.appearance) == "system")
        #expect(!FileManager.default.fileExists(atPath: url.path))

        // 先装入非默认值，再重读坏文件，才能发现残留的旧内存设置。
        try #require(JSONStore.save(["deletionConfirmation": JSONValue.bool(false)], to: url) == nil)
        await store.load(dataDirectory: dir.path)
        try #require(!store.settingBool(.deletionConfirmation))
        let original = Data("{broken".utf8)
        try original.write(to: url)
        await store.load(dataDirectory: dir.path)
        #expect(store.settings.isEmpty)
        #expect(store.settingBool(.deletionConfirmation))
        #expect(store.settingString(.appearance) == "system")
        #expect(try Data(contentsOf: url) == original)
    }

    @Test("启动立即应用深色、浅色和跟随系统，不依赖打开设置页")
    func startupAppliesAppearance() async throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let app = NSApplication.shared
        let previous = app.appearance
        defer { app.appearance = previous }
        let url = dir.appendingPathComponent("global-settings.json")
        let cases: [(String, NSAppearance.Name?)] = [
            ("dark", .darkAqua), ("light", .aqua), ("system", nil)
        ]
        for (mode, expected) in cases {
            // 每次先设成不同的外观，省掉启动副作用时必须失败。
            app.appearance = NSAppearance(named: expected == .aqua ? .darkAqua : .aqua)
            try #require(JSONStore.save(["appearance": JSONValue.string(mode)], to: url) == nil)
            let store = AppStore()
            await store.load(dataDirectory: dir.path)
            #expect(store.settingString(.appearance) == mode)
            #expect(app.appearance?.name == expected)
        }
    }

    @Test("常用设置可操作，分组里的每一项都真的渲染出来")
    func everyGroupedSettingIsRendered() async throws {
        // 设置页不再有「尚未提供」这一类死机制：分组里列出的每一项都必须
        // 在真实设置页上渲染出控件。判据从「某个 view 属性的返回值」改成
        // 「实际入口可见」—— 后者才挡得住「只留数据、界面静默不画」。
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AppStore()
        store.ownsInterfaceLanguage = false
        await store.load(dataDirectory: dir.path)

        // ⚠️ **不改 `InterfaceLanguageStore.shared`**：测试进程里别的套件
        //    （如「界面语言」）按当前语言取表，这里动全局会把它们打红。
        //    渲染时把 `environment(\.locale)` 钉成 `zh-Hans`（见 `renderSettingsText`），
        //    中文是源语言、取不到译文就返回 key，所以这里可以断言中文原文。
        //
        // ⚠️ `metadata` 组不用 `GroupLabel`（它自己用 `Section` 标题分区），
        //    所以它断言分区标题，其余组断言分组标题本身。
        let expected: [SettingsGroups.GroupId: [String]] = [
            .appearance: ["外观", "跟随系统"],
            .library: ["删除游戏前弹确认"],
            .language: ["界面语言", "首选语言版本", "次选语言版本", "启动非偏好语言版时提示"],
            .launch: ["自动识别未装引擎的游戏", "启动前自动诊断"],
            .data: ["数据目录", "版本", "平台"],
            .metadata: ["资料语言", "整理资料的模型", "搜索来源", "按名称搜索的方式"],
        ]
        #expect(Set(expected.keys) == Set(SettingsGroups.groups.map(\.id)),
                "每个分组都要有可见文案判据，否则新分组会静默漏验")

        for group in SettingsGroups.groups {
            let text = try await renderSettingsText(group: group.id, store: store)
            #expect(!text.isEmpty, "分组「\(group.id.title)」渲染成了空白")
            let titleShown = group.id == .metadata
                ? text.contains("作品信息")
                : text.contains(group.id.title)
            #expect(titleShown, "分组「\(group.id.title)」的标题没渲染出来：\(text)")
            for label in expected[group.id] ?? [] {
                #expect(text.contains(label), "分组「\(group.id.title)」里看不到「\(label)」：\(text)")
            }
            // 「尚未实现」那套机制必须彻底消失（不是藏起来）：
            // 这两条文案已从 en/ja 表里删掉，任何语言下都不该再画出来。
            #expect(!text.contains("尚未实现"), "分组「\(group.id.title)」仍在渲染「尚未实现」标记")
            #expect(!text.contains("尚未提供的选项"), "分组「\(group.id.title)」仍在渲染「尚未提供的选项」")
            #expect(!text.contains("Not Implemented") && !text.contains("未実装"),
                    "分组「\(group.id.title)」仍在渲染「尚未实现」的译文")
        }
    }

    /// 渲染真实设置页并取回屏幕上的文字（离屏窗口 + OCR，判据与其它界面测试一致）。
    private func renderSettingsText(group: SettingsGroups.GroupId, store: AppStore) async throws -> String {
        _ = NSApplication.shared
        let size = CGSize(width: 900, height: 900)
        let hosting = NSHostingView(rootView: SettingsPage(initialGroup: group)
            .environmentObject(store)
            .environment(\.locale, Locale(identifier: "zh-Hans"))
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(
            contentRect: NSRect(origin: CGPoint(x: -6000, y: -6000), size: size),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(250))
        hosting.layoutSubtreeIfNeeded()
        let bitmap = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        try VNImageRequestHandler(cgImage: #require(bitmap.cgImage)).perform([request])
        return (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: " ")
    }
}
