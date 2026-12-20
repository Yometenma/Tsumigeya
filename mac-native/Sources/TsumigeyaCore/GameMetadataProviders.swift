// 原生免 API 第三方游戏数据源：Steam、VNDB、itch.io 的统一检索、链接识别与详情解析。
import Foundation

public enum MetadataProviderKind: String, CaseIterable, Sendable, Identifiable {
    case dlsite, steam, vndb, itch, bangumi, aiManual
    public var id: String { rawValue }
}

public struct ProviderSearchHit: Sendable, Equatable, Identifiable {
    public let provider: MetadataProviderKind
    public let externalID: String
    public let title: String
    public let subtitle: String?
    public let coverUrl: String?
    public let pageUrl: String

    public var id: String { "\(provider.rawValue):\(externalID)" }

    public init(
        provider: MetadataProviderKind,
        externalID: String,
        title: String,
        subtitle: String? = nil,
        coverUrl: String? = nil,
        pageUrl: String
    ) {
        self.provider = provider
        self.externalID = externalID
        self.title = title
        self.subtitle = subtitle
        self.coverUrl = coverUrl
        self.pageUrl = pageUrl
    }
}

public enum DirectWorkReference: Sendable, Equatable {
    case dlsite(rj: String, category: String?)
    case steam(appID: String)
    case vndb(id: String)
    case itch(url: String)
    case bangumi(id: String)

    /// 从用户粘贴的编号或商品链接自动识别对应平台。
    public static func detect(_ input: String) -> DirectWorkReference? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let dl = DlsiteLookup.workReference(trimmed) {
            return .dlsite(rj: dl.rj, category: dl.category)
        }

        // Steam：支持商店页链接或显式 `steam:12345` / `app/12345`
        if let appID = parseSteamAppID(trimmed) {
            return .steam(appID: appID)
        }

        // VNDB：支持 `v17` / `V12345` 或 `https://vndb.org/v17`
        if let vndbID = parseVNDBID(trimmed) {
            return .vndb(id: vndbID)
        }

        // itch.io：支持 `https://<creator>.itch.io/<slug>`
        if let itchURL = parseItchURL(trimmed) {
            return .itch(url: itchURL)
        }

        // Bangumi：支持 `bgm:12345` 或 `https://bgm.tv/subject/12345`
        if let bgmID = parseBangumiID(trimmed) {
            return .bangumi(id: bgmID)
        }

        return nil
    }

    public static func parseSteamAppID(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let regex = try? NSRegularExpression(pattern: #"(?i)^(?:steam:|app/)(\d{2,9})$"#),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let r = Range(match.range(at: 1), in: trimmed) {
            return String(trimmed[r])
        }
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: candidate),
              let host = url.host?.lowercased(),
              ["store.steampowered.com", "steampowered.com", "steamdb.info"].contains(host) else {
            return nil
        }
        let segments = url.path.split(separator: "/").map(String.init)
        guard segments.count >= 2, segments[0].lowercased() == "app",
              segments[1].allSatisfy(\.isNumber), (2...9).contains(segments[1].count) else {
            return nil
        }
        return segments[1]
    }

    public static func parseVNDBID(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.range(of: #"^[Vv]\d{1,7}$"#, options: .regularExpression) != nil {
            return "v" + trimmed.dropFirst()
        }
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: candidate),
              let host = url.host?.lowercased(),
              ["vndb.org", "www.vndb.org"].contains(host) else {
            return nil
        }
        guard let first = url.path.split(separator: "/").first.map(String.init),
              first.range(of: #"^[Vv]\d{1,7}$"#, options: .regularExpression) != nil else {
            return nil
        }
        return "v" + first.dropFirst()
    }

    public static func parseItchURL(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = MetadataNetwork.publicURL(candidate),
              let host = url.host?.lowercased(),
              host.hasSuffix(".itch.io"),
              host != "www.itch.io",
              host != "itch.io" else {
            return nil
        }
        let segments = url.path.split(separator: "/").map(String.init)
        guard let slug = segments.first, !slug.isEmpty else { return nil }
        return "https://\(host)/\(slug)"
    }

    public static func parseBangumiID(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let regex = try? NSRegularExpression(pattern: #"(?i)^(?:bgm:|bangumi:|subject/)(\d{1,9})$"#),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let r = Range(match.range(at: 1), in: trimmed) {
            return String(trimmed[r])
        }
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: candidate),
              let host = url.host?.lowercased(),
              ["bgm.tv", "www.bgm.tv", "bangumi.tv", "www.bangumi.tv", "chii.in"].contains(host) else {
            return nil
        }
        let segments = url.path.split(separator: "/").map(String.init)
        guard segments.count >= 2, segments[0].lowercased() == "subject",
              segments[1].allSatisfy(\.isNumber), (1...9).contains(segments[1].count) else {
            return nil
        }
        return segments[1]
    }

    /// 从游戏目录检测本地 `steam_appid.txt`（仅读取纯数字 AppID）。
    public static func detectSteamAppID(inGamePath gamePath: String, fileManager: FileManager = .default) -> String? {
        var isDir: ObjCBool = false
        let dir: String
        if fileManager.fileExists(atPath: gamePath, isDirectory: &isDir), isDir.boolValue {
            dir = gamePath
        } else {
            dir = (gamePath as NSString).deletingLastPathComponent
        }
        let appIDFile = (dir as NSString).appendingPathComponent("steam_appid.txt")
        guard let data = fileManager.contents(atPath: appIDFile), data.count <= 64,
              let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.allSatisfy(\.isNumber), (2...9).contains(raw.count) else {
            return nil
        }
        return raw
    }
}

/// 统一管理 Steam / VNDB / itch.io 的直连搜索与详情抓取。
public actor NativeMetadataService {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private let transport: Transport?
    private let minIntervalMs: Int
    private var lastRequestByProvider: [MetadataProviderKind: ContinuousClock.Instant] = [:]

    public init(transport: Transport? = nil, minIntervalMs: Int = 350) {
        self.transport = transport
        self.minIntervalMs = minIntervalMs
    }

    private func waitSlot(for provider: MetadataProviderKind) async throws {
        try Task.checkCancellation()
        guard minIntervalMs > 0 else { return }
        while let previous = lastRequestByProvider[provider] {
            let remaining = previous.advanced(by: .milliseconds(minIntervalMs)) - .now
            if remaining <= .zero { break }
            try await Task.sleep(for: remaining)
            try Task.checkCancellation()
        }
        lastRequestByProvider[provider] = .now
    }

    private func send(_ request: URLRequest, maxBytes: Int = 3 * 1024 * 1024) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        if let transport {
            (data, response) = try await transport(request)
        } else {
            if let url = request.url {
                try await MetadataNetwork.checkPublicHost(url)
            }
            (data, response) = try await MetadataNetwork.request(request, maxBytes: maxBytes)
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else {
            throw MetadataFailure(L10n.string("站点返回了无效响应，请稍后重试。"))
        }
        return (data, http)
    }

    // MARK: - 统一分发

    public func search(provider: MetadataProviderKind, keyword: String, language: MetadataLanguage) async throws -> [ProviderSearchHit] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        switch provider {
        case .steam: return try await searchSteam(keyword: trimmed, language: language)
        case .vndb: return try await searchVNDB(keyword: trimmed, language: language)
        case .itch: return try await searchItch(keyword: trimmed)
        case .bangumi: return try await searchBangumi(keyword: trimmed, language: language)
        default: return []
        }
    }

    public func fetch(provider: MetadataProviderKind, externalID: String, language: MetadataLanguage) async throws -> DlsiteWork {
        switch provider {
        case .steam: return try await fetchSteam(appID: externalID, language: language)
        case .vndb: return try await fetchVNDB(id: externalID, language: language)
        case .itch: return try await fetchItch(urlString: externalID)
        case .bangumi: return try await fetchBangumi(id: externalID, language: language)
        default: throw MetadataFailure(L10n.string("不支持的数据源类型。"))
        }
    }

    // MARK: - Steam

    private static func steamLanguage(_ language: MetadataLanguage) -> String {
        switch language {
        case .simplifiedChinese: return "schinese"
        case .traditionalChinese: return "tchinese"
        case .japanese: return "japanese"
        case .english: return "english"
        case .korean: return "koreana"
        }
    }

    public func searchSteam(keyword: String, language: MetadataLanguage) async throws -> [ProviderSearchHit] {
        try await waitSlot(for: .steam)
        var components = URLComponents(string: "https://store.steampowered.com/api/storesearch/")!
        components.queryItems = [
            URLQueryItem(name: "term", value: keyword),
            URLQueryItem(name: "l", value: Self.steamLanguage(language)),
            URLQueryItem(name: "cc", value: "US")
        ]
        guard let url = components.url else { throw MetadataFailure(L10n.string("Steam 搜索地址无效。")) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, http) = try await send(request)
        guard http.statusCode == 200 else {
            throw MetadataFailure(String(format: L10n.string("Steam 搜索失败（HTTP %@），请稍后重试。"), "\(http.statusCode)"))
        }
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data).objectValue else {
            throw MetadataFailure(L10n.string("无法解析 Steam 搜索结果。"))
        }
        let items = root["items"]?.arrayValue ?? []
        var hits: [ProviderSearchHit] = []
        var seen: Set<String> = []
        for item in items.prefix(15) {
            guard let obj = item.objectValue,
                  let id = obj["id"]?.intValue,
                  let name = obj["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty else { continue }
            let appID = String(id)
            guard seen.insert(appID).inserted else { continue }
            let cover = obj["tiny_image"]?.stringValue.flatMap(MetadataNetwork.publicURL)?.absoluteString
            hits.append(ProviderSearchHit(
                provider: .steam,
                externalID: appID,
                title: name,
                subtitle: "AppID \(appID)",
                coverUrl: cover,
                pageUrl: "https://store.steampowered.com/app/\(appID)"
            ))
        }
        return hits
    }

    public func fetchSteam(appID rawID: String, language: MetadataLanguage) async throws -> DlsiteWork {
        let appID = DirectWorkReference.parseSteamAppID(rawID) ?? rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !appID.isEmpty, appID.allSatisfy(\.isNumber) else {
            throw MetadataFailure(L10n.string("请输入有效的 Steam AppID 或商店链接。"))
        }
        try await waitSlot(for: .steam)
        var components = URLComponents(string: "https://store.steampowered.com/api/appdetails")!
        components.queryItems = [
            URLQueryItem(name: "appids", value: appID),
            URLQueryItem(name: "l", value: Self.steamLanguage(language))
        ]
        guard let url = components.url else { throw MetadataFailure(L10n.string("Steam 详情地址无效。")) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, http) = try await send(request)
        guard http.statusCode == 200 else {
            throw MetadataFailure(String(format: L10n.string("获取 Steam 作品信息失败（HTTP %@）。"), "\(http.statusCode)"))
        }
        return try Self.parseSteamAppDetails(data: data, appID: appID, language: language)
    }

    public static func parseSteamAppDetails(data: Data, appID: String, language: MetadataLanguage) throws -> DlsiteWork {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data).objectValue,
              let wrapper = root[appID]?.objectValue,
              wrapper["success"]?.boolValue == true,
              let detail = wrapper["data"]?.objectValue else {
            throw MetadataFailure(L10n.string("未在 Steam 找到该作品信息，可能已下架或地区受限。"))
        }
        guard let title = detail["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            throw MetadataFailure(L10n.string("Steam 作品信息缺少标题。"))
        }

        let developers = (detail["developers"]?.arrayValue ?? []).compactMap(\.stringValue)
        let publishers = (detail["publishers"]?.arrayValue ?? []).compactMap(\.stringValue)
        let circle = developers.first ?? publishers.first
        let creators = DLsitePageData.unique(developers + publishers)

        let cover = detail["header_image"]?.stringValue.flatMap(MetadataNetwork.publicURL)?.absoluteString
        let screenshots = DLsitePageData.unique(
            (detail["screenshots"]?.arrayValue ?? []).prefix(8).compactMap {
                ($0.objectValue?["path_full"]?.stringValue ?? $0.objectValue?["path_thumbnail"]?.stringValue)
                    .flatMap(MetadataNetwork.publicURL)?.absoluteString
            }
        )

        let shortDesc = detail["short_description"]?.stringValue.flatMap(DLsitePageData.plainText)
        let aboutDesc = detail["about_the_game"]?.stringValue.flatMap(DLsitePageData.plainText)
        let description = (aboutDesc?.count ?? 0) > (shortDesc?.count ?? 0) ? aboutDesc : (shortDesc ?? aboutDesc)

        let releaseDate = detail["release_date"]?.objectValue?["date"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)

        let genreObjects = (detail["genres"]?.arrayValue ?? []).compactMap(\.objectValue)
        let genreNames = genreObjects.compactMap { $0["description"]?.stringValue }
        let genreIDs = Set(genreObjects.compactMap { $0["id"]?.stringValue })
        let workType: String?
        if genreIDs.contains("3") { workType = "RPG" }
        else if genreIDs.contains("25") { workType = "ADV" }
        else if genreIDs.contains("28") || genreIDs.contains("2") { workType = "SLN" }
        else if genreIDs.contains("1") { workType = "ACT" }
        else { workType = nil }

        let supportedRaw = detail["supported_languages"]?.stringValue ?? ""
        let languages = parseSteamLanguages(supportedRaw)

        var platforms: [String] = []
        if let plat = detail["platforms"]?.objectValue {
            if plat["windows"]?.boolValue == true { platforms.append("Windows") }
            if plat["mac"]?.boolValue == true { platforms.append("macOS") }
            if plat["linux"]?.boolValue == true { platforms.append("Linux") }
        }

        var work = DlsiteWork(
            rj: "",
            title: title,
            circle: circle,
            coverUrl: cover,
            workType: workType,
            description: description,
            fetchedAt: ISO8601.now(),
            releaseDate: releaseDate?.isEmpty == true ? nil : releaseDate,
            tags: DLsitePageData.unique(genreNames),
            languages: languages,
            sampleImageURLs: screenshots,
            creators: creators,
            supportedSystems: platforms.isEmpty ? nil : platforms.joined(separator: " / ")
        )
        work.source = "steam"
        work.externalID = appID
        work.sourceURLs = ["https://store.steampowered.com/app/\(appID)"]
        work.metadataLanguage = language.rawValue
        return work
    }

    private static func parseSteamLanguages(_ raw: String) -> [String] {
        let lower = raw.lowercased()
        var codes: [String] = []
        if lower.contains("simplified chinese") || raw.contains("简体中文") { codes.append("CHI_HANS") }
        if lower.contains("traditional chinese") || raw.contains("繁体中文") || raw.contains("繁體中文") { codes.append("CHI_HANT") }
        if lower.contains("japanese") || raw.contains("日语") || raw.contains("日本語") { codes.append("JPN") }
        if lower.contains("english") || raw.contains("英语") || raw.contains("英語") { codes.append("ENG") }
        if lower.contains("korean") || raw.contains("韩语") || raw.contains("韓国語") { codes.append("KO_KR") }
        return DLsitePageData.unique(codes)
    }

    // MARK: - VNDB (Kana API v2)

    public func searchVNDB(keyword: String, language: MetadataLanguage) async throws -> [ProviderSearchHit] {
        try await waitSlot(for: .vndb)
        let body: [String: JSONValue] = [
            "filters": .array([.string("search"), .string("="), .string(keyword)]),
            "fields": .string("id, title, alttitle, released, image.url, developers.name"),
            "sort": .string("searchrank"),
            "results": .int(15)
        ]
        var request = URLRequest(url: URL(string: "https://api.vndb.org/kana/vn")!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, http) = try await send(request)
        guard http.statusCode == 200 else {
            throw MetadataFailure(String(format: L10n.string("VNDB 搜索失败（HTTP %@），请稍后重试。"), "\(http.statusCode)"))
        }
        return Self.parseVNDBSearchResults(data: data, language: language)
    }

    public static func parseVNDBSearchResults(data: Data, language: MetadataLanguage) -> [ProviderSearchHit] {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data).objectValue,
              let results = root["results"]?.arrayValue else { return [] }
        var hits: [ProviderSearchHit] = []
        for item in results {
            guard let obj = item.objectValue,
                  let id = obj["id"]?.stringValue,
                  let primaryTitle = obj["title"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !primaryTitle.isEmpty else { continue }
            let alt = obj["alttitle"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayTitle: String
            if language == .japanese || language == .simplifiedChinese || language == .traditionalChinese,
               let alt, !alt.isEmpty {
                displayTitle = alt
            } else {
                displayTitle = primaryTitle
            }
            let dev = obj["developers"]?.arrayValue?.first?.objectValue?["name"]?.stringValue
            let released = obj["released"]?.stringValue
            let subtitleParts = [dev, released, displayTitle != primaryTitle ? primaryTitle : nil].compactMap { $0 }.filter { !$0.isEmpty }
            let cover = obj["image"]?.objectValue?["url"]?.stringValue.flatMap(MetadataNetwork.publicURL)?.absoluteString
            hits.append(ProviderSearchHit(
                provider: .vndb,
                externalID: id,
                title: displayTitle,
                subtitle: subtitleParts.isEmpty ? id : subtitleParts.joined(separator: " · "),
                coverUrl: cover,
                pageUrl: "https://vndb.org/\(id)"
            ))
        }
        return hits
    }

    public func fetchVNDB(id rawID: String, language: MetadataLanguage) async throws -> DlsiteWork {
        guard let id = DirectWorkReference.parseVNDBID(rawID) else {
            throw MetadataFailure(L10n.string("请输入有效的 VNDB 编号（如 v17）或作品链接。"))
        }
        try await waitSlot(for: .vndb)
        let body: [String: JSONValue] = [
            "filters": .array([.string("id"), .string("="), .string(id)]),
            "fields": .string("id, title, alttitle, titles.lang, titles.title, titles.official, released, description, image.url, screenshots.url, developers.name, languages, platforms, tags.name, tags.spoiler, tags.rating")
        ]
        var request = URLRequest(url: URL(string: "https://api.vndb.org/kana/vn")!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, http) = try await send(request)
        guard http.statusCode == 200 else {
            throw MetadataFailure(String(format: L10n.string("获取 VNDB 作品信息失败（HTTP %@）。"), "\(http.statusCode)"))
        }
        return try Self.parseVNDBDetail(data: data, requestedID: id, language: language)
    }

    public static func parseVNDBDetail(data: Data, requestedID: String, language: MetadataLanguage) throws -> DlsiteWork {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data).objectValue,
              let detail = root["results"]?.arrayValue?.first?.objectValue else {
            throw MetadataFailure(L10n.string("未在 VNDB 找到该作品。"))
        }
        let id = detail["id"]?.stringValue ?? requestedID
        let primaryTitle = detail["title"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let altTitle = detail["alttitle"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)

        let preferredCodes: [String]
        switch language {
        case .simplifiedChinese: preferredCodes = ["zh-Hans", "zh-Hant", "ja", "en"]
        case .traditionalChinese: preferredCodes = ["zh-Hant", "zh-Hans", "ja", "en"]
        case .japanese: preferredCodes = ["ja", "en"]
        case .english: preferredCodes = ["en", "ja"]
        case .korean: preferredCodes = ["ko", "ja", "en"]
        }

        let titles = (detail["titles"]?.arrayValue ?? []).compactMap(\.objectValue)
        var localizedTitle: String?
        for code in preferredCodes {
            if let match = titles.first(where: { $0["lang"]?.stringValue == code && $0["official"]?.boolValue == true })?["title"]?.stringValue
                ?? titles.first(where: { $0["lang"]?.stringValue == code })?["title"]?.stringValue,
               !match.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                localizedTitle = match.trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        let title = localizedTitle ?? (altTitle?.isEmpty == false ? altTitle : nil) ?? primaryTitle
        guard !title.isEmpty else {
            throw MetadataFailure(L10n.string("VNDB 作品缺少标题。"))
        }
        let titleSub = (altTitle?.isEmpty == false && altTitle != title)
            ? altTitle
            : (primaryTitle != title && !primaryTitle.isEmpty ? primaryTitle : nil)

        let developers = DLsitePageData.unique((detail["developers"]?.arrayValue ?? []).compactMap { $0.objectValue?["name"]?.stringValue })
        let cover = detail["image"]?.objectValue?["url"]?.stringValue.flatMap(MetadataNetwork.publicURL)?.absoluteString
        let screenshots = DLsitePageData.unique(
            (detail["screenshots"]?.arrayValue ?? []).prefix(8).compactMap {
                $0.objectValue?["url"]?.stringValue.flatMap(MetadataNetwork.publicURL)?.absoluteString
            }
        )
        let description = detail["description"]?.stringValue.flatMap(cleanVNDBDescription)
        let releaseDate = detail["released"]?.stringValue.flatMap { $0 == "TBA" || $0.isEmpty ? nil : $0 }

        let tagEntries = (detail["tags"]?.arrayValue ?? []).compactMap { item -> (String, Double)? in
            guard let obj = item.objectValue,
                  (obj["spoiler"]?.intValue ?? 0) == 0,
                  let name = obj["name"]?.stringValue, !name.isEmpty else { return nil }
            let rating: Double
            if case .double(let d) = obj["rating"] { rating = d }
            else if let i = obj["rating"]?.intValue { rating = Double(i) }
            else { rating = 0 }
            return (name, rating)
        }.sorted { $0.1 > $1.1 }
        let tags = DLsitePageData.unique(tagEntries.prefix(15).map(\.0))

        let langMap: [String: String] = [
            "zh-Hans": "CHI_HANS", "zh-Hant": "CHI_HANT",
            "ja": "JPN", "en": "ENG", "ko": "KO_KR",
            "es": "SPA", "de": "GER", "fr": "FRE"
        ]
        let languages = DLsitePageData.unique((detail["languages"]?.arrayValue ?? []).compactMap {
            $0.stringValue.flatMap { langMap[$0] }
        })
        let platforms = DLsitePageData.unique((detail["platforms"]?.arrayValue ?? []).compactMap(\.stringValue))

        var work = DlsiteWork(
            rj: "",
            title: title,
            titleSub: titleSub,
            circle: developers.first,
            coverUrl: cover,
            workType: "ADV",
            description: description,
            fetchedAt: ISO8601.now(),
            releaseDate: releaseDate,
            tags: tags,
            languages: languages,
            sampleImageURLs: screenshots,
            creators: developers,
            supportedSystems: platforms.isEmpty ? nil : platforms.joined(separator: " / ")
        )
        work.source = "vndb"
        work.externalID = id
        work.sourceURLs = ["https://vndb.org/\(id)"]
        work.metadataLanguage = language.rawValue
        return work
    }

    public static func cleanVNDBDescription(_ raw: String) -> String? {
        var text = raw
        text = text.replacingOccurrences(of: #"(?is)\[spoiler\].*?\[/spoiler\]"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?is)\[url=[^\]]*\](.*?)\[/url\]"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)\[/?(?:b|i|u|s|code|quote|raw)\]"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"\r\n"#, with: "\n")
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - itch.io

    public func searchItch(keyword: String) async throws -> [ProviderSearchHit] {
        try await waitSlot(for: .itch)
        var components = URLComponents(string: "https://itch.io/search")!
        components.queryItems = [URLQueryItem(name: "q", value: keyword)]
        guard let url = components.url else { throw MetadataFailure(L10n.string("itch.io 搜索地址无效。")) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Safari/537.36", forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        let (data, http) = try await send(request)
        guard http.statusCode == 200, let html = String(data: data, encoding: .utf8) else {
            throw MetadataFailure(String(format: L10n.string("itch.io 搜索失败（HTTP %@），请直接粘贴作品页链接重试。"), "\(http.statusCode)"))
        }
        return Self.parseItchSearchHTML(html)
    }

    private static let itchCellRegex = try! NSRegularExpression(pattern: #"(?is)<div\b[^>]*class="[^"]*\bgame_cell\b[^"]*"[^>]*>"#)
    private static let itchLinkRegex = try! NSRegularExpression(pattern: #"(?is)<a\b[^>]*class="[^"]*\btitle\b[^"]*"[^>]*href="(https://[^"]+)"[^>]*>(.*?)</a>"#)
    private static let itchAuthorRegex = try! NSRegularExpression(pattern: #"(?is)class="[^"]*\bgame_author\b[^"]*"[^>]*>.*?<a[^>]*>(.*?)</a>"#)
    private static let itchImgRegex = try! NSRegularExpression(pattern: #"(?is)(?:data-lazy_src|src)="(https://img\.itch\.zone/[^"]+)""#)

    public static func parseItchSearchHTML(_ html: String) -> [ProviderSearchHit] {
        let ns = html as NSString
        let matches = itchCellRegex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [] }

        var hits: [ProviderSearchHit] = []
        var seen: Set<String> = []
        for (idx, match) in matches.enumerated() {
            let start = match.range.location
            let end = idx + 1 < matches.count ? matches[idx + 1].range.location : min(ns.length, start + 6000)
            guard start < end else { continue }
            let chunk = ns.substring(with: NSRange(location: start, length: end - start))
            let chunkNS = chunk as NSString
            let chunkRange = NSRange(location: 0, length: chunkNS.length)

            guard let linkMatch = itchLinkRegex.firstMatch(in: chunk, range: chunkRange) else {
                continue
            }
            let rawHref = chunkNS.substring(with: linkMatch.range(at: 1))
            guard let pageURL = DirectWorkReference.parseItchURL(rawHref), seen.insert(pageURL).inserted else { continue }

            let rawTitle = chunkNS.substring(with: linkMatch.range(at: 2))
            let title = DLsitePageData.plainText(rawTitle)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else { continue }

            var author: String?
            if let am = itchAuthorRegex.firstMatch(in: chunk, range: chunkRange) {
                author = DLsitePageData.plainText(chunkNS.substring(with: am.range(at: 1)))
            }

            var cover: String?
            if let im = itchImgRegex.firstMatch(in: chunk, range: chunkRange) {
                cover = MetadataNetwork.publicURL(chunkNS.substring(with: im.range(at: 1)))?.absoluteString
            }

            hits.append(ProviderSearchHit(
                provider: .itch,
                externalID: pageURL,
                title: title,
                subtitle: author,
                coverUrl: cover,
                pageUrl: pageURL
            ))
            if hits.count >= 15 { break }
        }
        return hits
    }

    public func fetchItch(urlString: String) async throws -> DlsiteWork {
        guard let normalized = DirectWorkReference.parseItchURL(urlString),
              let url = URL(string: normalized) else {
            throw MetadataFailure(L10n.string("请输入有效的 itch.io 作品页链接（https://作者.itch.io/作品名）。"))
        }
        try await waitSlot(for: .itch)
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Safari/537.36", forHTTPHeaderField: "User-Agent")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        let (data, http) = try await send(request)
        guard http.statusCode == 200, let html = String(data: data, encoding: .utf8) else {
            throw MetadataFailure(String(format: L10n.string("获取 itch.io 作品页失败（HTTP %@）。"), "\(http.statusCode)"))
        }
        return try Self.parseItchDetailHTML(html, pageURL: normalized)
    }

    public static func parseItchDetailHTML(_ html: String, pageURL: String) throws -> DlsiteWork {
        let jsonLD = extractItchJSONLD(html)
        let ogTitle = DLsiteParser.metaContent(html, property: "og:title")
        let ogImage = DLsiteParser.metaContent(html, property: "og:image")
        let ogDesc = DLsiteParser.metaContent(html, property: "og:description")

        var title = jsonLD?["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        var circle = jsonLD?["author"]?.objectValue?["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)

        if (title == nil || title?.isEmpty == true), let ogTitle {
            if let byRange = ogTitle.range(of: " by ", options: .backwards) {
                title = String(ogTitle[..<byRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if circle == nil {
                    circle = String(ogTitle[byRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } else {
                title = ogTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        guard let title, !title.isEmpty else {
            throw MetadataFailure(L10n.string("无法从该 itch.io 页面提取作品标题。"))
        }

        let cover = (jsonLD?["image"]?.stringValue ?? ogImage).flatMap(MetadataNetwork.publicURL)?.absoluteString
        let description = (jsonLD?["description"]?.stringValue ?? ogDesc).flatMap(DLsitePageData.plainText)
        let releaseDate = jsonLD?["datePublished"]?.stringValue.map { String($0.prefix(10)) }
        let os = jsonLD?["operatingSystem"]?.stringValue

        var tags: [String] = []
        if let genre = jsonLD?["genre"]?.stringValue { tags.append(genre) }
        if let genres = jsonLD?["genre"]?.arrayValue { tags += genres.compactMap(\.stringValue) }
        if let tagRegex = try? NSRegularExpression(pattern: #"(?is)href="https://itch\.io/games/tag-[^"]+"[^>]*>(.*?)</a>"#) {
            let ns = html as NSString
            for m in tagRegex.matches(in: html, range: NSRange(location: 0, length: ns.length)).prefix(12) {
                if let tag = DLsitePageData.plainText(ns.substring(with: m.range(at: 1))) {
                    tags.append(tag)
                }
            }
        }

        var screenshots: [String] = []
        if let shotRegex = try? NSRegularExpression(pattern: #"(?is)data-image_lightbox="true"[^>]*href="(https://img\.itch\.zone/[^"]+)""#) {
            let ns = html as NSString
            for m in shotRegex.matches(in: html, range: NSRange(location: 0, length: ns.length)).prefix(8) {
                if let addr = MetadataNetwork.publicURL(ns.substring(with: m.range(at: 1)))?.absoluteString {
                    screenshots.append(addr)
                }
            }
        }

        let workType = inferWorkType(from: tags)

        var work = DlsiteWork(
            rj: "",
            title: title,
            circle: circle,
            coverUrl: cover,
            workType: workType,
            description: description,
            fetchedAt: ISO8601.now(),
            releaseDate: releaseDate,
            tags: DLsitePageData.unique(tags),
            sampleImageURLs: DLsitePageData.unique(screenshots),
            supportedSystems: os
        )
        work.source = "itch"
        work.externalID = pageURL
        work.sourceURLs = [pageURL]
        return work
    }

    private static func extractItchJSONLD(_ html: String) -> [String: JSONValue]? {
        func findGame(_ value: JSONValue) -> [String: JSONValue]? {
            if let obj = value.objectValue {
                let type = obj["@type"]?.stringValue ?? ""
                if ["VideoGame", "SoftwareApplication", "Product"].contains(type) { return obj }
                if let graph = obj["@graph"] { return findGame(graph) }
            }
            return value.arrayValue?.compactMap(findGame).first
        }
        return DLsitePageData.scripts(html) { $0.contains("application/ld+json") }.compactMap(findGame).first
    }

    // MARK: - Bangumi (bgm.tv)

    private static let bangumiUserAgent = "Tsumigeya/1.3 (https://github.com/Yometenma/Tsumigeya)"

    public func searchBangumi(keyword: String, language: MetadataLanguage) async throws -> [ProviderSearchHit] {
        try await waitSlot(for: .bangumi)
        let url = URL(string: "https://api.bgm.tv/v0/search/subjects?limit=12")!
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.bangumiUserAgent, forHTTPHeaderField: "User-Agent")
        let payload: [String: Any] = [
            "keyword": keyword,
            "filter": ["type": [4]] // type 4 = 游戏
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, http) = try await send(request)
        guard (200...299).contains(http.statusCode) else {
            throw MetadataFailure(String(format: L10n.string("Bangumi 搜索失败（HTTP %lld）。"), Int64(http.statusCode)))
        }
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data).objectValue,
              let items = root["data"]?.arrayValue else {
            return []
        }
        return items.compactMap { item -> ProviderSearchHit? in
            guard let obj = item.objectValue,
                  let idInt = obj["id"]?.intValue else { return nil }
            let id = String(idInt)
            let name = obj["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let nameCN = obj["name_cn"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let preferCN = language == .simplifiedChinese || language == .traditionalChinese
            let title = preferCN ? (nameCN.isEmpty ? name : nameCN) : (name.isEmpty ? nameCN : name)
            guard !title.isEmpty else { return nil }
            let subtitle = (preferCN && !name.isEmpty && name != title) ? name : (obj["date"]?.stringValue)
            let cover = obj["images"]?.objectValue?["common"]?.stringValue
                ?? obj["images"]?.objectValue?["large"]?.stringValue
                ?? obj["images"]?.objectValue?["medium"]?.stringValue
            return ProviderSearchHit(
                provider: .bangumi,
                externalID: id,
                title: title,
                subtitle: subtitle,
                coverUrl: cover,
                pageUrl: "https://bgm.tv/subject/\(id)"
            )
        }
    }

    public func fetchBangumi(id: String, language: MetadataLanguage) async throws -> DlsiteWork {
        let cleanID = DirectWorkReference.parseBangumiID(id) ?? id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, cleanID.allSatisfy(\.isNumber) else {
            throw MetadataFailure(L10n.string("无效的 Bangumi 条目编号。"))
        }
        try await waitSlot(for: .bangumi)
        let url = URL(string: "https://api.bgm.tv/v0/subjects/\(cleanID)")!
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.bangumiUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, http) = try await send(request)
        guard (200...299).contains(http.statusCode) else {
            throw MetadataFailure(String(format: L10n.string("读取 Bangumi 作品详情失败（HTTP %lld）。"), Int64(http.statusCode)))
        }
        return try Self.parseBangumiSubject(data, id: cleanID, language: language)
    }

    public static func parseBangumiSubject(_ data: Data, id: String, language: MetadataLanguage) throws -> DlsiteWork {
        guard let obj = try? JSONDecoder().decode(JSONValue.self, from: data).objectValue else {
            throw MetadataFailure(L10n.string("Bangumi 返回的数据格式无效。"))
        }
        let name = obj["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let nameCN = obj["name_cn"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let preferCN = language == .simplifiedChinese || language == .traditionalChinese
        let title = preferCN ? (nameCN.isEmpty ? name : nameCN) : (name.isEmpty ? nameCN : name)
        guard !title.isEmpty else {
            throw MetadataFailure(L10n.string("Bangumi 条目缺少作品标题。"))
        }

        let summary = obj["summary"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let releaseDate = obj["date"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cover = obj["images"]?.objectValue?["large"]?.stringValue
            ?? obj["images"]?.objectValue?["common"]?.stringValue
            ?? obj["images"]?.objectValue?["medium"]?.stringValue

        var tags: [String] = []
        if let rawTags = obj["tags"]?.arrayValue {
            for item in rawTags.prefix(16) {
                if let tagName = item.objectValue?["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !tagName.isEmpty {
                    tags.append(tagName)
                }
            }
        }

        var circle: String?
        if let infobox = obj["infobox"]?.arrayValue {
            for row in infobox {
                guard let key = row.objectValue?["key"]?.stringValue else { continue }
                if ["开发", "发行", "制作", "社团", "开发商"].contains(key) {
                    if let str = row.objectValue?["value"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
                        circle = str
                        break
                    }
                }
            }
        }

        var work = DlsiteWork(
            rj: "",
            title: title,
            titleSub: (name != title && !name.isEmpty) ? name : nil,
            circle: circle,
            coverUrl: cover,
            workType: inferWorkType(from: tags),
            description: summary?.isEmpty == true ? nil : summary,
            fetchedAt: ISO8601.now(),
            releaseDate: releaseDate?.isEmpty == true ? nil : releaseDate,
            tags: DLsitePageData.unique(tags)
        )
        work.source = "bangumi"
        work.externalID = id
        work.sourceURLs = ["https://bgm.tv/subject/\(id)"]
        work.metadataLanguage = preferCN && !nameCN.isEmpty ? MetadataLanguage.simplifiedChinese.rawValue : MetadataLanguage.japanese.rawValue
        return work
    }

    private static func inferWorkType(from tags: [String]) -> String? {
        let joined = tags.joined(separator: " ").lowercased()
        if joined.contains("role playing") || joined.contains("rpg") { return "RPG" }
        if joined.contains("visual novel") || joined.contains("adventure") || joined.contains("interactive fiction") { return "ADV" }
        if joined.contains("simulation") || joined.contains("strategy") { return "SLN" }
        if joined.contains("action") || joined.contains("platformer") || joined.contains("shooter") { return "ACT" }
        if joined.contains("puzzle") { return "PZL" }
        return nil
    }
}
