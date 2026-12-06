import Foundation

/// 开发运行时的语言表桥接（只在 Debug 生效）。`Text("中文")` 只查 `Bundle.main` 的 `<lang>.lproj`：
/// 打包版由 `scripts/package-macos.sh` 把语言表平铺到 `Contents/Resources/`，而 `swift run` / 快照验收
/// 走 SwiftPM 产物目录，那里没有 `.lproj`。这里把 `Bundle.module` 的 `en` / `ja` 复制到
/// `Bundle.main.resourcePath` 一次；打包版目标已存在，直接跳过。
enum DevLocalizationBridge {
    static func installIfNeeded() {
        #if DEBUG
        let fm = FileManager.default
        guard let resourcePath = Bundle.main.resourcePath else { return }
        for code in ["en", "ja"] {
            let destination = URL(fileURLWithPath: resourcePath).appendingPathComponent("\(code).lproj")
            if fm.fileExists(atPath: destination.path) { continue }
            guard let source = Bundle.module.url(forResource: code, withExtension: "lproj") else { continue }
            try? fm.copyItem(at: source, to: destination)
        }
        #endif
    }
}
