// 用户自选本地封面的安全存取：统一存放在 `<dataDir>/covers/`，以 `local-cover://<filename>`
// 保存在元数据里，避免泄露绝对路径或阻塞离线显示，删除游戏时同步清理。
import Foundation

public enum LocalCoverStore {
    public static let schemePrefix = "local-cover://"
    public static let maxBytes = 16 * 1024 * 1024

    public static func isLocalCover(_ address: String?) -> Bool {
        guard let address else { return false }
        return address.hasPrefix(schemePrefix)
    }

    /// 校验文件名仅含单段安全字符，防止路径穿越。
    public static func fileURL(for address: String, dataDir: String) -> URL? {
        guard address.hasPrefix(schemePrefix), !dataDir.isEmpty else { return nil }
        let name = String(address.dropFirst(schemePrefix.count))
        guard !name.isEmpty,
              !name.contains("/"),
              !name.contains("\\"),
              !name.contains(".."),
              name.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else {
            return nil
        }
        let dir = coversDirectory(dataDir: dataDir)
        let candidate = dir.appendingPathComponent(name).standardizedFileURL
        guard candidate.deletingLastPathComponent() == dir.standardizedFileURL else { return nil }
        return candidate
    }

    public static func coversDirectory(dataDir: String) -> URL {
        URL(fileURLWithPath: dataDir, isDirectory: true).appendingPathComponent("covers", isDirectory: true)
    }

    /// 按魔数检测常见栅格图片格式，不盲信文件扩展名。
    public static func detectImageExtension(_ data: Data) -> String? {
        guard data.count >= 12, data.count <= maxBytes else { return nil }
        let bytes = [UInt8](data.prefix(12))
        // PNG: 89 50 4E 47 0D 0A 1A 0A
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return "png" }
        // JPEG: FF D8 FF
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        // GIF: GIF87a / GIF89a
        if bytes.starts(with: [0x47, 0x49, 0x46, 0x38]) { return "gif" }
        // WebP: RIFF....WEBP
        if bytes.starts(with: [0x52, 0x49, 0x46, 0x46]) && bytes[8...11].elementsEqual([0x57, 0x45, 0x42, 0x50]) {
            return "webp"
        }
        // HEIF / AVIF (ftyp box)
        if bytes[4...7].elementsEqual([0x66, 0x74, 0x79, 0x70]) { return "heic" }
        return nil
    }

    /// 保存本地图片文件到 `<dataDir>/covers/` 并返回 `local-cover://...` 标识。
    public static func save(
        sourceFileURL: URL,
        dataDir: String,
        gameId: String,
        fileManager: FileManager = .default
    ) throws -> String {
        guard !dataDir.isEmpty else {
            throw MetadataFailure(L10n.string("数据目录尚未就绪，无法保存本地封面。"))
        }
        let data: Data
        do {
            data = try Data(contentsOf: sourceFileURL)
        } catch {
            throw MetadataFailure(L10n.string("无法读取所选图片文件。"))
        }
        return try save(data: data, dataDir: dataDir, gameId: gameId, fileManager: fileManager)
    }

    public static func save(
        data: Data,
        dataDir: String,
        gameId: String,
        fileManager: FileManager = .default
    ) throws -> String {
        guard data.count <= maxBytes else {
            throw MetadataFailure(L10n.string("图片文件超过 16 MB 上限，请换一张更小的图片。"))
        }
        guard let ext = detectImageExtension(data) else {
            throw MetadataFailure(L10n.string("不支持的图片格式，请选择 PNG、JPG、WebP、GIF 或 HEIC 图片。"))
        }
        let safeID = gameId.replacingOccurrences(of: #"[^A-Za-z0-9_-]"#, with: "", options: .regularExpression)
        guard !safeID.isEmpty else {
            throw MetadataFailure(L10n.string("游戏编号无效，无法保存封面。"))
        }

        let dir = coversDirectory(dataDir: dataDir)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)

        let token = String(UUID().uuidString.prefix(8)).lowercased()
        let filename = "game-\(safeID)-\(token).\(ext)"
        let target = dir.appendingPathComponent(filename)
        try data.write(to: target, options: .atomic)

        // 清理该游戏早先遗留的旧本地封面（保留刚写入的新文件）。
        remove(dataDir: dataDir, gameId: safeID, keeping: filename, fileManager: fileManager)
        return schemePrefix + filename
    }

    public static func remove(
        dataDir: String,
        gameId: String,
        keeping keepFilename: String? = nil,
        fileManager: FileManager = .default
    ) {
        let safeID = gameId.replacingOccurrences(of: #"[^A-Za-z0-9_-]"#, with: "", options: .regularExpression)
        guard !safeID.isEmpty, !dataDir.isEmpty else { return }
        let dir = coversDirectory(dataDir: dataDir)
        guard let entries = try? fileManager.contentsOfDirectory(atPath: dir.path) else { return }
        let prefix = "game-\(safeID)-"
        for name in entries where name.hasPrefix(prefix) && name != keepFilename {
            try? fileManager.removeItem(at: dir.appendingPathComponent(name))
        }
    }
}
