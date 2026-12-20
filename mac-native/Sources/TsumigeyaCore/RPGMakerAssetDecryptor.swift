// 纯 Swift RPG Maker MV/MZ 加密资源只读还原器（参考 Petschko 公开规范）。
// 仅在内存中只读还原，绝不修改游戏原文件，可供封面截取或本地 CG 鉴赏复用。
import Foundation

public enum RPGMakerAssetDecryptor {
    /// RPG Maker MV/MZ 加密文件固定的 16 字节伪头（"RPGMV\0\0\0\0\x03\x01\0\0\0\0\0"）。
    public static let fakeHeader: [UInt8] = [
        0x52, 0x50, 0x47, 0x4D, 0x56, 0x00, 0x00, 0x00,
        0x00, 0x03, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00
    ]

    /// 标准 PNG 文件前 16 字节（签名 + IHDR 块头），可用于无密钥只读还原 `.rpgmvp` / `.png_`。
    public static let pngHeader: [UInt8] = [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52
    ]

    public static let encryptedImageExtensions: Set<String> = ["rpgmvp", "png_"]

    public static func isEncryptedAsset(_ data: Data) -> Bool {
        data.count >= 32 && Array(data.prefix(16)) == fakeHeader
    }

    /// 无密钥只读还原 `.rpgmvp` / `.png_` 为标准 PNG 数据。
    public static func decryptPNG(_ encryptedData: Data) -> Data? {
        guard isEncryptedAsset(encryptedData) else { return nil }
        var out = Data(capacity: encryptedData.count - 16)
        out.append(contentsOf: pngHeader)
        out.append(encryptedData.subdata(in: 32..<encryptedData.count))
        return out
    }

    /// 使用 `System.json` 中的 32 位十六进制 `encryptionKey` 还原任意 MV/MZ 加密资源（图片/音频/视频）。
    public static func decrypt(_ encryptedData: Data, encryptionKeyHex: String) -> Data? {
        guard isEncryptedAsset(encryptedData),
              let keyBytes = parseHexKey(encryptionKeyHex),
              keyBytes.count == 16 else {
            return nil
        }
        var out = Data(capacity: encryptedData.count - 16)
        for i in 0..<16 {
            out.append(encryptedData[16 + i] ^ keyBytes[i])
        }
        out.append(encryptedData.subdata(in: 32..<encryptedData.count))
        return out
    }

    /// 从游戏目录读取 `data/System.json` 或 `www/data/System.json` 中的 `encryptionKey`。
    public static func readEncryptionKey(in gameFolder: URL, fileManager: FileManager = .default) -> String? {
        for rel in ["data/System.json", "www/data/System.json"] {
            let url = gameFolder.appendingPathComponent(rel)
            guard let data = fileManager.contents(atPath: url.path),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let key = obj["encryptionKey"] as? String,
                  !key.isEmpty else { continue }
            return key
        }
        return nil
    }

    /// 枚举游戏图片目录（`img/pictures`、`img/titles1` 等）中的加密图片文件。
    public static func listEncryptedImages(
        in gameFolder: URL,
        limit: Int = 200,
        fileManager: FileManager = .default
    ) -> [URL] {
        var results: [URL] = []
        let candidateRoots = [
            gameFolder.appendingPathComponent("img"),
            gameFolder.appendingPathComponent("www/img")
        ]
        for imgRoot in candidateRoots {
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: imgRoot.path, isDirectory: &isDir), isDir.boolValue,
                  let enumerator = fileManager.enumerator(
                    at: imgRoot,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                  ) else { continue }
            for case let url as URL in enumerator {
                guard encryptedImageExtensions.contains(url.pathExtension.lowercased()) else { continue }
                results.append(url)
                if results.count >= limit { return results }
            }
        }
        return results
    }

    /// 构造加密数据（供单测往返验证）。
    public static func encrypt(_ plainData: Data, encryptionKeyHex: String) -> Data? {
        guard plainData.count >= 16,
              let keyBytes = parseHexKey(encryptionKeyHex),
              keyBytes.count == 16 else {
            return nil
        }
        var out = Data(capacity: plainData.count + 16)
        out.append(contentsOf: fakeHeader)
        for i in 0..<16 {
            out.append(plainData[i] ^ keyBytes[i])
        }
        out.append(plainData.subdata(in: 16..<plainData.count))
        return out
    }

    private static func parseHexKey(_ hex: String) -> [UInt8]? {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count == 32 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(16)
        var idx = clean.startIndex
        for _ in 0..<16 {
            let next = clean.index(idx, offsetBy: 2)
            guard let b = UInt8(clean[idx..<next], radix: 16) else { return nil }
            bytes.append(b)
            idx = next
        }
        return bytes
    }
}
