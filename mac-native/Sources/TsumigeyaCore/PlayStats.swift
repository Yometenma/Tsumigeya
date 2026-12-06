// 游玩时长与最近游玩记录：存放在 `<dataDir>/play-stats.json`，按游戏 ID 索引。
// 保留顶层与单条记录内的未知字段；损坏原件不覆盖，写入一律走 `JSONStore` 原子替换。
import Foundation

public struct PlayStatsRecord: Sendable, Equatable {
    public var totalSeconds: Int
    public var sessions: Int
    public var lastPlayedAt: String?
    public var unknownFields: [String: JSONValue]

    public init(
        totalSeconds: Int = 0,
        sessions: Int = 0,
        lastPlayedAt: String? = nil,
        unknownFields: [String: JSONValue] = [:]
    ) {
        self.totalSeconds = max(0, totalSeconds)
        self.sessions = max(0, sessions)
        self.lastPlayedAt = lastPlayedAt
        self.unknownFields = unknownFields
    }

    init?(json: JSONValue) {
        guard let object = json.objectValue else { return nil }
        let total = object["totalSeconds"]?.intValue ?? 0
        let count = object["sessions"]?.intValue ?? 0
        let last = object["lastPlayedAt"]?.stringValue
        let known: Set<String> = ["totalSeconds", "sessions", "lastPlayedAt"]
        var unknown: [String: JSONValue] = [:]
        for (key, value) in object where !known.contains(key) {
            unknown[key] = value
        }
        self.init(totalSeconds: total, sessions: count, lastPlayedAt: last, unknownFields: unknown)
    }

    func toJSONValue() -> JSONValue {
        var object = unknownFields
        object["totalSeconds"] = .int(max(0, totalSeconds))
        object["sessions"] = .int(max(0, sessions))
        if let lastPlayedAt, !lastPlayedAt.isEmpty {
            object["lastPlayedAt"] = .string(lastPlayedAt)
        }
        return .object(object)
    }
}

public enum PlayStatsStore {
    private static let lock = NSLock()

    public static func fileURL(dataDir: String) -> URL {
        URL(fileURLWithPath: dataDir).appendingPathComponent("play-stats.json")
    }

    /// 只读加载全部游玩统计；文件缺失或损坏返回空表，绝不覆盖原件。
    public static func load(dataDir: String) -> [String: PlayStatsRecord] {
        guard !dataDir.isEmpty else { return [:] }
        lock.lock()
        defer { lock.unlock() }
        let url = fileURL(dataDir: dataDir)
        guard case .loaded(let raw) = JSONStore.load([String: JSONValue].self, from: url, quarantineCorrupt: false) else {
            return [:]
        }
        var result: [String: PlayStatsRecord] = [:]
        for (id, value) in raw {
            if let record = PlayStatsRecord(json: value) {
                result[id] = record
            }
        }
        return result
    }

    /// 记录一次完整游玩会话并原子落盘，保留未知字段；原件损坏时中止写入并返回错误。
    @discardableResult
    public static func recordSession(
        dataDir: String,
        gameID: String,
        startedAt: Date,
        endedAt: Date = Date()
    ) -> Result<PlayStatsRecord, LibraryIntake.Failure> {
        guard !dataDir.isEmpty, !gameID.isEmpty else {
            return .failure(.init(L10n.string("数据目录或游戏编号为空。")))
        }
        let duration = max(0, Int(endedAt.timeIntervalSince(startedAt).rounded()))
        lock.lock()
        defer { lock.unlock() }
        let url = fileURL(dataDir: dataDir)
        var raw: [String: JSONValue] = [:]
        switch JSONStore.load([String: JSONValue].self, from: url, quarantineCorrupt: false) {
        case .loaded(let existing):
            raw = existing
        case .missing:
            raw = [:]
        case .corrupt(let failure):
            return .failure(.init(String(format: L10n.string("无法读取游玩记录：%@"), "\(failure.reason)")))
        }

        var record = raw[gameID].flatMap(PlayStatsRecord.init(json:)) ?? PlayStatsRecord()
        record.totalSeconds += duration
        record.sessions += 1
        record.lastPlayedAt = isoString(from: endedAt)
        raw[gameID] = record.toJSONValue()

        if let error = JSONStore.save(raw, to: url) {
            return .failure(.init(String(format: L10n.string("保存游玩记录失败：%@"), "\(error)")))
        }
        return .success(record)
    }

    public static func isoString(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    public static func parseDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFrac.date(from: raw) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }

    /// 格式化总游玩时长。
    public static func formatDuration(seconds: Int) -> String {
        let clamped = max(0, seconds)
        if clamped < 60 {
            return L10n.string("不足 1 分钟")
        }
        let totalMinutes = clamped / 60
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours == 0 {
            return String(format: L10n.string("%lld 分钟"), Int64(minutes))
        }
        if minutes == 0 {
            return String(format: L10n.string("%lld 小时"), Int64(hours))
        }
        return String(format: L10n.string("%lld 小时 %lld 分钟"), Int64(hours), Int64(minutes))
    }

    /// 按界面 locale 格式化上次游玩时间；无法解析时回退原串。
    public static func formatLastPlayed(_ raw: String?, locale: Locale) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        guard let date = parseDate(raw) else { return raw }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
