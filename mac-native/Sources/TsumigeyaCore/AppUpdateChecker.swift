// 纯 Swift 应用更新检查器（macOS / iOS 双端共享）：查询 GitHub Releases 最新版本并用 Semver 对比。
// 所有下载与页面链接均校验 HTTPS 与 GitHub 域名白名单，不引入第三方更新框架依赖。
import Foundation

public enum AppUpdatePlatform: String, Sendable, Equatable {
    case macOS
    case iOS

    public static var current: AppUpdatePlatform {
        #if os(macOS)
        return .macOS
        #else
        return .iOS
        #endif
    }

    var preferredAssetSuffix: String {
        switch self {
        case .macOS: return ".dmg"
        case .iOS: return ".ipa"
        }
    }
}

public struct AppReleaseInfo: Sendable, Equatable {
    public let version: String
    public let tagName: String
    public let title: String
    public let notes: String
    public let pageURL: URL
    public let assetName: String?
    public let assetURL: URL?
    public let publishedAt: String?

    public init(
        version: String,
        tagName: String,
        title: String,
        notes: String,
        pageURL: URL,
        assetName: String? = nil,
        assetURL: URL? = nil,
        publishedAt: String? = nil
    ) {
        self.version = version
        self.tagName = tagName
        self.title = title
        self.notes = notes
        self.pageURL = pageURL
        self.assetName = assetName
        self.assetURL = assetURL
        self.publishedAt = publishedAt
    }
}

public enum AppUpdateStatus: Sendable, Equatable {
    case upToDate(current: String, latest: AppReleaseInfo)
    case updateAvailable(current: String, latest: AppReleaseInfo)

    public var latest: AppReleaseInfo {
        switch self {
        case .upToDate(_, let info), .updateAvailable(_, let info):
            return info
        }
    }

    public var hasUpdate: Bool {
        if case .updateAvailable = self { return true }
        return false
    }
}

public enum AppUpdateError: Error, LocalizedError, Sendable, Equatable {
    case httpStatus(Int)
    case invalidResponse(String)

    public var message: String {
        switch self {
        case .httpStatus(let code):
            return String(format: L10n.string("检查更新失败（HTTP %lld），请稍后重试。"), Int64(code))
        case .invalidResponse(let detail):
            return String(format: L10n.string("无法解析版本发布信息：%@"), detail)
        }
    }

    public var errorDescription: String? { message }
}

public enum AppUpdateChecker {
    public static let defaultLatestReleaseURL = URL(
        string: "https://api.github.com/repos/Yometenma/Tsumigeya/releases/latest"
    )!

    private static let allowedHosts: Set<String> = [
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
    ]

    public static func checkLatest(
        currentVersion: String,
        platform: AppUpdatePlatform = .current,
        endpoint: URL = defaultLatestReleaseURL,
        transport: (@Sendable (URLRequest) async throws -> (Data, URLResponse))? = nil
    ) async throws -> AppUpdateStatus {
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        request.httpMethod = "GET"
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Tsumigeya/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response): (Data, URLResponse)
        if let transport {
            (data, response) = try await transport(request)
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.httpCookieStorage = nil
            let session = URLSession(configuration: config)
            defer { session.finishTasksAndInvalidate() }
            (data, response) = try await session.data(for: request)
        }

        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.invalidResponse("非 HTTP 响应")
        }
        guard (200...299).contains(http.statusCode) else {
            throw AppUpdateError.httpStatus(http.statusCode)
        }
        guard data.count <= 2 * 1024 * 1024 else {
            throw AppUpdateError.invalidResponse("响应体过大")
        }

        let release = try parseRelease(from: data, platform: platform)
        return compare(currentVersion: currentVersion, latest: release)
    }

    public static func parseRelease(from data: Data, platform: AppUpdatePlatform) throws -> AppReleaseInfo {
        let root: JSONValue
        do {
            root = try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            throw AppUpdateError.invalidResponse("JSON 格式无效")
        }
        guard let obj = root.objectValue else {
            throw AppUpdateError.invalidResponse("根节点不是对象")
        }
        guard let tagName = obj["tag_name"]?.stringValue, !tagName.isEmpty else {
            throw AppUpdateError.invalidResponse("缺少 tag_name")
        }
        let version = Semver.normalize(tagName)
        guard !version.isEmpty else {
            throw AppUpdateError.invalidResponse("版本号为空")
        }
        guard let pageURLString = obj["html_url"]?.stringValue,
              let pageURL = validatedGitHubURL(pageURLString) else {
            throw AppUpdateError.invalidResponse("缺少有效的发布页链接")
        }

        let title = obj["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = obj["body"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let publishedAt = obj["published_at"]?.stringValue

        var assetName: String?
        var assetURL: URL?
        if let assets = obj["assets"]?.arrayValue {
            let suffix = platform.preferredAssetSuffix
            for item in assets {
                guard let assetObj = item.objectValue,
                      let name = assetObj["name"]?.stringValue,
                      name.lowercased().hasSuffix(suffix),
                      let urlString = assetObj["browser_download_url"]?.stringValue,
                      let url = validatedGitHubURL(urlString) else {
                    continue
                }
                assetName = name
                assetURL = url
                break
            }
        }

        return AppReleaseInfo(
            version: version,
            tagName: tagName,
            title: (title?.isEmpty == false ? title! : tagName),
            notes: notes,
            pageURL: pageURL,
            assetName: assetName,
            assetURL: assetURL,
            publishedAt: publishedAt
        )
    }

    public static func compare(currentVersion: String, latest: AppReleaseInfo) -> AppUpdateStatus {
        let current = Semver.normalize(currentVersion)
        // 开发构建（"dev" / 空串）不误报为旧版，但仍返回最新信息供查看。
        guard !current.isEmpty, current.lowercased() != "dev" else {
            return .upToDate(current: currentVersion, latest: latest)
        }
        if Semver.compare(latest.version, current) > 0 {
            return .updateAvailable(current: current, latest: latest)
        }
        return .upToDate(current: current, latest: latest)
    }

    private static func validatedGitHubURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              allowedHosts.contains(host) else {
            return nil
        }
        return url
    }
}
