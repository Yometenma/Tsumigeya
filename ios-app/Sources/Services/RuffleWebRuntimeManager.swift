import Foundation
import TsumigeyaCore

/// 管理 Ruffle（Adobe Flash Player 开源模拟器）WebAssembly 运行时：
/// 按需从官方 GitHub Releases 拉取最新 `web-selfhosted.zip` 解压到 `<dataDir>/runtimes/ruffle-web/`。
actor RuffleWebRuntimeManager {
    static let shared = RuffleWebRuntimeManager()

    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/ruffle-rs/ruffle/releases/latest")!

    func runtimeDirectory(dataDir: String) -> URL {
        URL(fileURLWithPath: dataDir, isDirectory: true)
            .appendingPathComponent("runtimes/ruffle-web", isDirectory: true)
    }

    func isInstalled(dataDir: String) -> Bool {
        let dir = runtimeDirectory(dataDir: dataDir)
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.appendingPathComponent("ruffle.js").path) else {
            return false
        }
        let items = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
        return items.contains { $0.lowercased().hasSuffix(".wasm") }
    }

    /// 在目录中探测 Flash `.swf` 入口文件（多个 `.swf` 时优先选择体积最大的主文件）。
    nonisolated static func detectSWF(in folderURL: URL, preferredFile: String? = nil) -> String? {
        let fm = FileManager.default
        if let preferredFile, preferredFile.lowercased().hasSuffix(".swf") {
            let name = URL(fileURLWithPath: preferredFile).lastPathComponent
            if fm.fileExists(atPath: folderURL.appendingPathComponent(name).path) {
                return name
            }
        }
        guard let items = try? fm.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let swfs = items.compactMap { url -> (name: String, size: Int)? in
            guard url.pathExtension.lowercased() == "swf",
                  let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  vals.isRegularFile == true else { return nil }
            return (url.lastPathComponent, vals.fileSize ?? 0)
        }
        return swfs.max { lhs, rhs in
            if lhs.size != rhs.size { return lhs.size < rhs.size }
            return lhs.name > rhs.name
        }?.name
    }

    func install(dataDir: String, onProgress: @escaping @Sendable (Double) -> Void) async throws {
        let fm = FileManager.default
        let targetDir = runtimeDirectory(dataDir: dataDir)
        let parentDir = targetDir.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        onProgress(0.05)
        let downloadURL = try await resolveLatestSelfHostedZipURL()

        let tempZip = fm.temporaryDirectory.appendingPathComponent("tsmg-ruffle-web-\(UUID().uuidString).zip")
        let stagingDir = parentDir.appendingPathComponent("ruffle-web-staging-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: tempZip)
            try? fm.removeItem(at: stagingDir)
        }

        onProgress(0.15)
        let (downloadedTmp, response) = try await URLSession.shared.download(from: downloadURL)
        defer { try? fm.removeItem(at: downloadedTmp) }
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw NSError(domain: "RuffleWeb", code: code, userInfo: [
                NSLocalizedDescriptionKey: L("下载 Ruffle Web 运行时失败（HTTP %lld），请稍后重试。", code)
            ])
        }
        try fm.moveItem(at: downloadedTmp, to: tempZip)
        onProgress(0.75)

        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        if let err = ZipReader.extract(archive: tempZip.path, to: stagingDir.path, fileManager: fm) {
            throw NSError(domain: "RuffleWeb", code: 2, userInfo: [
                NSLocalizedDescriptionKey: L("解压 Ruffle Web 运行时失败：%@", err)
            ])
        }

        let entries = (try? fm.contentsOfDirectory(atPath: stagingDir.path)) ?? []
        guard fm.fileExists(atPath: stagingDir.appendingPathComponent("ruffle.js").path),
              entries.contains(where: { $0.lowercased().hasSuffix(".wasm") }) else {
            throw NSError(domain: "RuffleWeb", code: 3, userInfo: [
                NSLocalizedDescriptionKey: L("下载的 Ruffle Web 运行时缺少必要文件，请稍后重试。")
            ])
        }

        onProgress(0.95)
        if fm.fileExists(atPath: targetDir.path) {
            try fm.removeItem(at: targetDir)
        }
        try fm.moveItem(at: stagingDir, to: targetDir)
        onProgress(1.0)
    }

    func remove(dataDir: String) throws {
        let fm = FileManager.default
        let dir = runtimeDirectory(dataDir: dataDir)
        if fm.fileExists(atPath: dir.path) {
            try fm.removeItem(at: dir)
        }
    }

    private func resolveLatestSelfHostedZipURL() async throws -> URL {
        var req = URLRequest(url: Self.latestReleaseAPIURL, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Tsumigeya", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let assets = json["assets"] as? [[String: Any]] else {
            throw NSError(domain: "RuffleWeb", code: 1, userInfo: [
                NSLocalizedDescriptionKey: L("无法获取 Ruffle 最新版本信息，请检查网络连接。")
            ])
        }
        for asset in assets {
            guard let name = asset["name"] as? String,
                  name.lowercased().hasSuffix("web-selfhosted.zip"),
                  let urlStr = asset["browser_download_url"] as? String,
                  let url = URL(string: urlStr) else { continue }
            return url
        }
        throw NSError(domain: "RuffleWeb", code: 1, userInfo: [
            NSLocalizedDescriptionKey: L("未在 Ruffle 发布页找到 WebAssembly 运行时包。")
        ])
    }
}
