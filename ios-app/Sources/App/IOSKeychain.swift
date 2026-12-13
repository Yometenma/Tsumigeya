import Foundation
import TsumigeyaCore

enum IOSKeychain {
    private static let service = "com.yomex.tsumigeya.ios.credentials"
    private struct StatusError: Error { let status: OSStatus }

    static func read(account: String) -> String {
        (try? KeychainCredential.read(service: service, account: account, makeError: StatusError.init)) ?? ""
    }

    @discardableResult
    static func write(_ value: String, account: String) -> Bool {
        guard !account.isEmpty else { return false }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try KeychainCredential.save(
                trimmed,
                service: service,
                account: account,
                makeDeleteError: StatusError.init,
                makeSaveError: StatusError.init)
            return true
        } catch {
            return false
        }
    }
}
