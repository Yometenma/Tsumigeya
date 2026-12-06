// SHA-256 校验（存档包、辅助脚本与游戏身份共享同一实现）。
import CryptoKit
import Foundation

public enum SHA256 {

    /// 计算一段数据的 SHA-256（小写十六进制 64 位）。
    public static func hex(_ input: [UInt8]) -> String {
        let digest = CryptoKit.SHA256.hash(data: input)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// 分块计算文件内容的 SHA-256，读不到文件时返回 nil。
    public static func hexOfFile(at path: String) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else {
            return nil
        }
        defer { try? handle.close() }
        var hasher = CryptoKit.SHA256()
        while let chunk = try? handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
