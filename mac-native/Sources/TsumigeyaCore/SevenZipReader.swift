// 基于 SWCompression (MIT，纯 Swift) 的双端 .7z 安全解压器（兼容 macOS / iOS）。
// 解压前逐条校验全部归档路径，拦截路径穿越、符号链接与超限条目。
import Foundation
import SWCompression

public enum SevenZipReader {
    public static let maxEntryCount = 100_000
    public static let maxTotalBytes: Int64 = 8 * 1024 * 1024 * 1024

    /// 安全解压 `.7z` 归档到目标目录；成功返回 `nil`，失败返回本地化错误说明。
    public static func extract(
        archive archivePath: String,
        to destinationDir: String,
        fileManager: FileManager = .default
    ) -> String? {
        guard fileManager.fileExists(atPath: archivePath) else {
            return String(format: L10n.string("找不到压缩包：%@"), archivePath)
        }
        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: archivePath), options: .mappedIfSafe)
            let entries = try SevenZipContainer.open(container: data)
            guard entries.count <= maxEntryCount else {
                return L10n.string(".7z 归档条目数量超出安全限制。")
            }

            // 动一个字节之前全量校验路径安全与体积上限
            var totalBytes: Int64 = 0
            var normalizedPaths: [String] = []
            normalizedPaths.reserveCapacity(entries.count)
            for entry in entries {
                let rawPath = entry.info.name
                let normalized = rawPath.replacingOccurrences(of: "\\", with: "/")
                do {
                    try Extract.assertSafeEntry(normalized)
                } catch {
                    return String(format: L10n.string("压缩包里的路径不安全：%@"), rawPath)
                }
                if let payload = entry.data {
                    totalBytes += Int64(payload.count)
                    guard totalBytes <= maxTotalBytes else {
                        return L10n.string(".7z 归档条目数量超出安全限制。")
                    }
                }
                normalizedPaths.append(normalized)
            }

            let destURL = URL(fileURLWithPath: destinationDir, isDirectory: true).standardizedFileURL
            try fileManager.createDirectory(at: destURL, withIntermediateDirectories: true)
            let resolvedDest = destURL.resolvingSymlinksInPath().path

            for (entry, relPath) in zip(entries, normalizedPaths) {
                let targetURL = destURL.appendingPathComponent(relPath).standardizedFileURL
                if entry.info.type == .directory {
                    try fileManager.createDirectory(at: targetURL, withIntermediateDirectories: true)
                    continue
                }
                guard entry.info.type == .regular else { continue }
                let parentURL = targetURL.deletingLastPathComponent()
                try fileManager.createDirectory(at: parentURL, withIntermediateDirectories: true)
                let resolvedParent = parentURL.resolvingSymlinksInPath().path
                guard resolvedParent == resolvedDest || resolvedParent.hasPrefix(resolvedDest + "/") else {
                    return String(format: L10n.string("压缩包里的路径不安全：%@"), entry.info.name)
                }
                try (entry.data ?? Data()).write(to: targetURL, options: .atomic)
            }
            return nil
        } catch {
            return String(format: L10n.string("解压 .7z 失败：%@"), error.localizedDescription)
        }
    }
}
