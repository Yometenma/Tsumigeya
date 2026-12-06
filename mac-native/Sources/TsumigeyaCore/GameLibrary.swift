// games.json 增删改：新增使用 max(数字 id) + 1（删除末项后可能复用 id，调用方须同步清理旁挂数据）。
import Foundation

public enum GameLibrary {

    public enum ValidationError: Error, Sendable, Equatable {
        case emptyTitle
        case emptyPath
        case duplicateTitle(existing: String)
        case invalidId

        public var message: String {
            switch self {
            case .emptyTitle: return L10n.string("游戏名不能为空")
            case .emptyPath: return L10n.string("游戏路径不能为空")
            case .duplicateTitle(let existing): return String(format: L10n.string("已经有同名游戏了（id %@）"), "\(existing)")
            case .invalidId: return L10n.string("游戏 id 不合法")
            }
        }
    }

    /// 新增或更新游戏记录（`requestedId == nil` 时按 `max(数字 id) + 1` 分配，保持 schema 兼容）。
    public static func save(
        into map: GameMap,
        draft: GameRecord,
        id requestedId: String? = nil
    ) -> Result<(map: GameMap, id: String, changed: Bool), ValidationError> {

        let title = draft.gameTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let path = draft.gamePath.trimmingCharacters(in: .whitespacesAndNewlines)

        if title.isEmpty { return .failure(.emptyTitle) }
        if path.isEmpty { return .failure(.emptyPath) }

        // id 决定是新增还是更新
        let id: String
        if let requestedId, !requestedId.isEmpty {
            // 更新：id 必须已存在
            guard map.games[requestedId] != nil else {
                return .failure(.invalidId)
            }
            id = requestedId
        } else {
            // 新增：max + 1
            let numericIds = map.games.keys.compactMap { Int($0) }
            id = String((numericIds.max() ?? 0) + 1)
        }

        // 查重（排除自己，否则更新时会与自己冲突）
        for (otherId, other) in map.games where otherId != id {
            if other.gameTitle.trimmingCharacters(in: .whitespaces).lowercased()
                == title.lowercased() {
                return .failure(.duplicateTitle(existing: otherId))
            }
        }

        // 组装记录（保留未知字段）
        var record = draft
        record.id = id
        record.gameTitle = title
        record.gamePath = path

        var updated = map
        // 更新时先继承旧记录的未知字段（用户没主动改的要去还在）
        if let old = map.games[id], record.unknownFields.isEmpty {
            record.unknownFields = old.unknownFields
        }
        updated.games[id] = record

        return .success((updated, id, true))
    }

    /// 从完整旧记录定点修改目录，不能走空扩展字段继承，否则清除最后一个键会恢复旧值。
    public static func settingSaveDirectory(
        in map: GameMap, gameId: String, directory: String?
    ) -> Result<GameMap, ValidationError> {
        guard var record = map.games[gameId] else { return .failure(.invalidId) }
        record.setSaveDirectoryOverride(directory)
        var updated = map
        updated.games[gameId] = record
        return .success(updated)
    }

    /// 仅从内存 map 移除记录（幂等）；磁盘旁挂数据由调用方清理。
    public static func remove(from map: GameMap, id: String) -> GameMap {
        var updated = map
        updated.games.removeValue(forKey: id)
        return updated
    }
}

// MARK: - 添加游戏

public enum GameImport {

    public struct Outcome: Sendable {
        public let selectedPath: String
        public let resolvedFolder: String
        public let ascendLevel: Int
        public let engine: EngineDefinition?
        /// 专用运行时由 LaunchPlanner 拼接；Wine 保留明确/唯一 EXE，多候选时留空待确认。
        public let entryPath: String
    }

    public static func inspect(
        selectedPath: String,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Outcome {
        let base = ImportTarget.stripTrailingSep(selectedPath)

        // 用 DetectPath.gameDirForFiles 取真正目录，避免 level 0 时把选中文件当成目录。
        var folder = base
        var level = 0
        var engine: EngineDefinition?

        for attempt in ImportTarget.attempts(selectedPath: base) {
            let probe: String
            if attempt.level == 0 {
                probe = attempt.path
            } else {
                probe = (attempt.path as NSString).appendingPathComponent("Game.exe")
            }
            if let found = EngineRegistry.detect(exe: probe, fileExists: fileExists) {
                if found.folder == "wine" {
                    if engine == nil {
                        folder = DetectPath.gameDirForFiles(probe)
                        level = attempt.level
                        engine = found
                    }
                    continue
                }
                folder = DetectPath.gameDirForFiles(probe)
                level = attempt.level
                engine = found
                break
            }
        }

        // 全都不认得时落回「用户所选文件的父目录」而不是它自己：
        // 游戏目录不会是用户选中的那个文件。
        if engine == nil {
            let parent = (base as NSString).deletingLastPathComponent
            folder = parent.isEmpty || parent == base ? base : parent
        }

        // 与专用运行时一样允许选择说明等普通文件；多个 EXE 仍由用户确认，不猜入口。
        let windowsEntries = engine == nil || engine?.folder == "wine" ? WineRuntime.primaryExecutables(in: folder) : []
        if engine == nil, !windowsEntries.isEmpty { engine = EngineRegistry.find(folder: "wine") }
        let entry: String
        if engine?.folder == "wine" {
            entry = WineRuntime.isExecutable(base) ? base : windowsEntries.count == 1 ? windowsEntries[0] : ""
        } else { entry = (folder as NSString).appendingPathComponent("Game.exe") }

        return Outcome(
            selectedPath: selectedPath,
            resolvedFolder: folder,
            ascendLevel: level,
            engine: engine,
            entryPath: entry
        )
    }
}
