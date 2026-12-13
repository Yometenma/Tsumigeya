import Foundation
import Testing
@testable import TsumigeyaCore

@Suite("AppUpdateCheckerAndWineFonts")
struct AppUpdateCheckerTests {

    @Test("解析 GitHub Release 并按平台挑选安装包与对比版本")
    func parseReleaseAndCompareVersions() throws {
        let json = """
        {
          "tag_name": "v1.3.0",
          "name": "Tsumigeya v1.3.0",
          "body": "新增封包解包与更新检查",
          "html_url": "https://github.com/Yometenma/Tsumigeya/releases/tag/v1.3.0",
          "published_at": "2026-12-13T00:00:00Z",
          "assets": [
            {
              "name": "Tsumigeya-1.3.0.dmg",
              "browser_download_url": "https://github.com/Yometenma/Tsumigeya/releases/download/v1.3.0/Tsumigeya-1.3.0.dmg"
            },
            {
              "name": "Tsumigeya-1.3.0-unsigned.ipa",
              "browser_download_url": "https://github.com/Yometenma/Tsumigeya/releases/download/v1.3.0/Tsumigeya-1.3.0-unsigned.ipa"
            }
          ]
        }
        """

        let macRelease = try AppUpdateChecker.parseRelease(from: Data(json.utf8), platform: .macOS)
        #expect(macRelease.version == "1.3.0")
        #expect(macRelease.assetName == "Tsumigeya-1.3.0.dmg")

        let iosRelease = try AppUpdateChecker.parseRelease(from: Data(json.utf8), platform: .iOS)
        #expect(iosRelease.assetName == "Tsumigeya-1.3.0-unsigned.ipa")

        let updateStatus = AppUpdateChecker.compare(currentVersion: "1.2.3", latest: macRelease)
        #expect(updateStatus.hasUpdate)

        let upToDate = AppUpdateChecker.compare(currentVersion: "1.3.0", latest: macRelease)
        #expect(!upToDate.hasUpdate)

        let devStatus = AppUpdateChecker.compare(currentVersion: "dev", latest: macRelease)
        #expect(!devStatus.hasUpdate)
    }

    @Test("拒绝非 GitHub 域名或非 HTTPS 的发布链接")
    func rejectsUntrustedReleaseURL() {
        let evil = """
        {
          "tag_name": "v9.9.9",
          "html_url": "https://evil.example.com/fake-release",
          "assets": []
        }
        """
        #expect(throws: AppUpdateError.self) {
            _ = try AppUpdateChecker.parseRelease(from: Data(evil.utf8), platform: .macOS)
        }
    }

    @Test("Wine 字体映射覆盖日文全角与中文常用字体名")
    func wineFontsIncludeLocalizedCJKNames() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-winefonts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let prefix = root.appendingPathComponent("prefix").path
        try WineRuntime.prepareFonts(
            prefix: prefix,
            force: true,
            availableFamilies: ["STHeiti", "Hiragino Kaku Gothic ProN", "Hiragino Mincho ProN"]
        )
        let reg = try String(contentsOfFile: prefix + ".fonts.reg", encoding: .utf16)
        #expect(reg.contains("\"ＭＳ ゴシック\"=\"Hiragino Kaku Gothic ProN\""))
        #expect(reg.contains("\"メイリオ\"=\"Hiragino Kaku Gothic ProN\""))
        #expect(reg.contains("\"ＭＳ 明朝\"=\"Hiragino Mincho ProN\""))
        #expect(reg.contains("\"微软雅黑\"=\"STHeiti\""))
    }
}
