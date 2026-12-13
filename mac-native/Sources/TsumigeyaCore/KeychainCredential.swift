// 通用系统钥匙串（kSecClassGenericPassword）读写封装，macOS 与 iOS 共享。
import Foundation
import Security

public enum KeychainCredential {
    private static func query(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public static func read(service: String, account: String, makeError: (OSStatus) -> Error) throws -> String {
        guard !account.isEmpty else { return "" }
        var q = query(service: service, account: account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw makeError(status)
        }
        return value
    }

    public static func save(
        _ value: String,
        service: String,
        account: String,
        makeDeleteError: (OSStatus) -> Error,
        makeSaveError: (OSStatus) -> Error
    ) throws {
        let q = query(service: service, account: account)
        if value.isEmpty {
            let status = SecItemDelete(q as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw makeDeleteError(status)
            }
            return
        }
        let attrs = [kSecValueData as String: Data(value.utf8)]
        var status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var item = q
            item.merge(attrs) { _, new in new }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw makeSaveError(status)
        }
    }
}
