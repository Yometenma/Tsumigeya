// Sparkle 2.x 应用内自动更新桥接（MIT）。
// 仅当正式包 Info.plist 配置了 SUFeedURL 时才启用 Sparkle，开发运行与单测自动回退至 GitHub Releases 检查。
import Foundation
#if canImport(Sparkle)
import Sparkle
#endif

@MainActor
final class SparkleUpdaterBridge {
    static let shared = SparkleUpdaterBridge()

    #if canImport(Sparkle)
    private var controller: SPUStandardUpdaterController?
    #endif

    private init() {
        #if canImport(Sparkle)
        if isConfigured {
            controller = SPUStandardUpdaterController(
                startingUpdater: true,
                updaterDelegate: nil,
                userDriverDelegate: nil
            )
        }
        #endif
    }

    var isConfigured: Bool {
        #if canImport(Sparkle)
        guard let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              !feed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return true
        #else
        return false
        #endif
    }

    /// 触发 Sparkle 应用内更新检查；未配置 appcast 时返回 `false` 以便回退到 GitHub Releases 检查。
    @discardableResult
    func checkForUpdates() -> Bool {
        #if canImport(Sparkle)
        guard let controller else { return false }
        controller.checkForUpdates(nil)
        return true
        #else
        return false
        #endif
    }
}
