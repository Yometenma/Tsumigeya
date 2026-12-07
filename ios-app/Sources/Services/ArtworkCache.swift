import Foundation
import TsumigeyaCore
import UIKit

@MainActor
final class ArtworkCache {
    static let shared = ArtworkCache()
    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    private init() {
        cache.countLimit = 200
    }

    func invalidate(_ key: String) {
        cache.removeObject(forKey: key as NSString)
    }

    func image(for coverAddress: String?, dataDir: String) async -> UIImage? {
        guard let address = coverAddress?.trimmingCharacters(in: .whitespacesAndNewlines),
              !address.isEmpty else { return nil }

        let cacheKey = "\(dataDir)|\(address)"
        if let hit = cache.object(forKey: cacheKey as NSString) {
            return hit
        }

        if let task = inFlight[cacheKey] {
            return await task.value
        }

        let task = Task<UIImage?, Never> {
            let loaded: UIImage?
            if LocalCoverStore.isLocalCover(address) {
                loaded = await Task.detached(priority: .utility) {
                    guard let fileURL = LocalCoverStore.fileURL(for: address, dataDir: dataDir),
                          let data = try? Data(contentsOf: fileURL) else { return nil }
                    return UIImage(data: data)
                }.value
            } else if let url = URL(string: address), Self.isAllowedRemoteCover(url) {
                var request = URLRequest(url: url, timeoutInterval: 15)
                request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
                if let (data, response) = try? await URLSession.shared.data(for: request),
                   let http = response as? HTTPURLResponse,
                   (200..<300).contains(http.statusCode) {
                    loaded = UIImage(data: data)
                } else {
                    loaded = nil
                }
            } else {
                loaded = nil
            }
            return loaded
        }

        inFlight[cacheKey] = task
        let result = await task.value
        inFlight.removeValue(forKey: cacheKey)
        if let result {
            cache.setObject(result, forKey: cacheKey as NSString)
        }
        return result
    }

    private static func isAllowedRemoteCover(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased() else { return false }
        let allowedSuffixes = [
            "dlsite.jp", "dlsite.com",
            "steamstatic.com", "akamaihd.net",
            "vndb.org",
            "itch.zone", "itch.io",
        ]
        return allowedSuffixes.contains { host == $0 || host.hasSuffix(".\($0)") }
    }
}
