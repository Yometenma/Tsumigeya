// 单游戏游玩状态、评分与个人攻略笔记持久化（独立旁挂 <dataDir>/user-notes.json）。
// 读写保留顶层未知字段，损坏原件不覆盖，单文件原子写入。
import Foundation

public enum GamePlayStatus: String, CaseIterable, Codable, Sendable, Identifiable {
    case untracked
    case wantToPlay
    case playing
    case completed
    case onHold

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .untracked: return L10n.string("未标记")
        case .wantToPlay: return L10n.string("想玩")
        case .playing: return L10n.string("在玩")
        case .completed: return L10n.string("已通关")
        case .onHold: return L10n.string("搁置")
        }
    }

    public var systemImage: String {
        switch self {
        case .untracked: return "circle.dashed"
        case .wantToPlay: return "bookmark"
        case .playing: return "play.circle.fill"
        case .completed: return "checkmark.seal.fill"
        case .onHold: return "pause.circle"
        }
    }
}

public struct GameUserNote: Codable, Sendable, Equatable {
    public var status: GamePlayStatus
    public var rating: Int?
    public var note: String
    public var updatedAt: String

    public init(
        status: GamePlayStatus = .untracked,
        rating: Int? = nil,
        note: String = "",
        updatedAt: String = ""
    ) {
        self.status = status
        self.rating = rating
        self.note = note
        self.updatedAt = updatedAt
    }

    public var isEmpty: Bool {
        status == .untracked && rating == nil && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public enum GameUserNotesStore {
    public static let filename = "user-notes.json"

    public static func filePath(dataDir: String) -> String {
        (dataDir as NSString).appendingPathComponent(filename)
    }

    public static func loadAll(dataDir: String, fileManager: FileManager = .default) -> [String: GameUserNote] {
        let path = filePath(dataDir: dataDir)
        guard let data = fileManager.contents(atPath: path),
              let root = try? JSONDecoder().decode(JSONValue.self, from: data).objectValue,
              let entries = root["notes"]?.objectValue else {
            return [:]
        }
        var result: [String: GameUserNote] = [:]
        for (gameID, value) in entries {
            guard let obj = value.objectValue else { continue }
            let status = GamePlayStatus(rawValue: obj["status"]?.stringValue ?? "") ?? .untracked
            let rating = obj["rating"]?.intValue.flatMap { (1...5).contains($0) ? $0 : nil }
            let note = obj["note"]?.stringValue ?? ""
            let updatedAt = obj["updatedAt"]?.stringValue ?? ""
            result[gameID] = GameUserNote(status: status, rating: rating, note: note, updatedAt: updatedAt)
        }
        return result
    }

    @discardableResult
    public static func save(
        gameID: String,
        entry: GameUserNote,
        dataDir: String,
        fileManager: FileManager = .default
    ) -> Bool {
        let path = filePath(dataDir: dataDir)
        var root: [String: JSONValue] = [:]
        if fileManager.fileExists(atPath: path) {
            guard let raw = fileManager.contents(atPath: path),
                  let parsed = try? JSONDecoder().decode(JSONValue.self, from: raw).objectValue else {
                // 损坏原件不覆盖
                return false
            }
            root = parsed
        }

        var notesMap = root["notes"]?.objectValue ?? [:]
        if entry.isEmpty {
            notesMap.removeValue(forKey: gameID)
        } else {
            var item: [String: JSONValue] = [
                "status": .string(entry.status.rawValue),
                "note": .string(entry.note),
                "updatedAt": .string(entry.updatedAt.isEmpty ? ISO8601DateFormatter().string(from: Date()) : entry.updatedAt),
            ]
            if let rating = entry.rating, (1...5).contains(rating) {
                item["rating"] = .int(rating)
            }
            notesMap[gameID] = .object(item)
        }
        root["notes"] = .object(notesMap)
        return writeAtomic(root, to: path, fileManager: fileManager)
    }

    @discardableResult
    public static func remove(gameID: String, dataDir: String, fileManager: FileManager = .default) -> Bool {
        save(gameID: gameID, entry: GameUserNote(), dataDir: dataDir, fileManager: fileManager)
    }

    private static func writeAtomic(_ root: [String: JSONValue], to path: String, fileManager: FileManager) -> Bool {
        do {
            let dir = (path as NSString).deletingLastPathComponent
            try fileManager.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(JSONValue.object(root))
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
