// RPG Maker 2000/2003（EasyRPG）`.lsd` 存档读写修改器：保留所有未知 chunk 与字段原样字节。
import Foundation

public struct EasyRPGSaveSlot: Sendable, Equatable, Identifiable {
    public let url: URL
    public let filename: String
    public let slotNumber: Int
    public let heroName: String
    public let heroLevel: Int
    public let heroHP: Int
    public var id: String { url.path }
}

public struct EasyRPGActorState: Sendable, Equatable, Identifiable {
    public let id: Int
    public var name: String
    public var level: Int?
    public var exp: Int?
    public var hp: Int?
    public var mp: Int?
    public var attackMod: Int?
    public var defenseMod: Int?
    public var spiritMod: Int?
    public var agilityMod: Int?
}

public struct EasyRPGItemEntry: Sendable, Equatable, Identifiable {
    public let itemID: Int
    public var name: String
    public var count: Int
    public var id: Int { itemID }
}

public struct EasyRPGSwitchEntry: Sendable, Equatable, Identifiable {
    public let id: Int
    public var name: String
    public var value: Bool
}

public struct EasyRPGVariableEntry: Sendable, Equatable, Identifiable {
    public let id: Int
    public var name: String
    public var value: Int32
}

public struct EasyRPGSaveData: Sendable, Equatable {
    struct RawChunk: Sendable, Equatable {
        let id: Int
        let payload: [UInt8]
    }
    public let url: URL
    public var gold: Int
    public var actors: [EasyRPGActorState]
    public var items: [EasyRPGItemEntry]
    public var switches: [EasyRPGSwitchEntry]
    public var variables: [EasyRPGVariableEntry]
    // 原始顶层 chunk 列表，写回时仅更新已修改的目标 chunk，其余原样输出。
    let rawTopChunks: [RawChunk]
    let trailingBytes: [UInt8]
}

public enum EasyRPGSaveEditor {

    public struct DatabaseNames: Sendable {
        public let actors: [Int: String]
        public let items: [Int: String]
        public let switches: [Int: String]
        public let variables: [Int: String]

        public static let empty = DatabaseNames(actors: [:], items: [:], switches: [:], variables: [:])
    }

    public static func loadDatabaseNames(in gameFolder: URL) -> DatabaseNames {
        let ldb = gameFolder.appendingPathComponent("RPG_RT.ldb")
        guard FileManager.default.fileExists(atPath: ldb.path),
              ldb.resolvingSymlinksInPath().path == ldb.path,
              let rows = try? RPG2000Database.texts(ldb) else {
            return .empty
        }
        var actors: [Int: String] = [:]
        var items: [Int: String] = [:]
        var switches: [Int: String] = [:]
        var variables: [Int: String] = [:]
        for row in rows where !row.name.isEmpty {
            switch row.section {
            case "actors": actors[row.id] = row.name
            case "items": items[row.id] = row.name
            case "switches": switches[row.id] = row.name
            case "variables": variables[row.id] = row.name
            default: break
            }
        }
        return DatabaseNames(actors: actors, items: items, switches: switches, variables: variables)
    }

    public static func listSlots(in gameFolder: URL) -> [EasyRPGSaveSlot] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: gameFolder.path) else { return [] }
        var slots: [EasyRPGSaveSlot] = []
        for name in names {
            let lower = name.lowercased()
            guard lower.hasPrefix("save"), lower.hasSuffix(".lsd") else { continue }
            let digits = String(lower.dropFirst(4).dropLast(4))
            guard let num = Int(digits), num >= 1 else { continue }
            let url = gameFolder.appendingPathComponent(name)
            guard url.resolvingSymlinksInPath().path == url.path,
                  let data = try? Data(contentsOf: url),
                  let preview = parseTitlePreview(data) else { continue }
            slots.append(EasyRPGSaveSlot(
                url: url,
                filename: name,
                slotNumber: num,
                heroName: preview.name,
                heroLevel: preview.level,
                heroHP: preview.hp
            ))
        }
        return slots.sorted { $0.slotNumber < $1.slotNumber }
    }

    public static func load(url: URL, names: DatabaseNames = .empty) throws -> EasyRPGSaveData {
        guard url.resolvingSymlinksInPath().path == url.path else {
            throw LCFError.invalid(L10n.string("存档文件是符号链接，拒绝读取。"))
        }
        let data = try Data(contentsOf: url)
        return try parse(data, url: url, names: names)
    }

    public static func parse(_ data: Data, url: URL, names: DatabaseNames = .empty) throws -> EasyRPGSaveData {
        let (bytes, bodyStart) = try LCF.open(data, expecting: "LcfSaveData")
        var offset = bodyStart
        var topChunks: [EasyRPGSaveData.RawChunk] = []
        while offset < bytes.count {
            guard let chunk = try LCF.readChunk(bytes, &offset) else { break }
            topChunks.append(.init(id: chunk.id, payload: Array(bytes[chunk.range])))
        }
        let trailing = offset < bytes.count ? Array(bytes[offset...]) : []

        var switches: [EasyRPGSwitchEntry] = []
        var variables: [EasyRPGVariableEntry] = []
        var actors: [EasyRPGActorState] = []
        var items: [EasyRPGItemEntry] = []
        var gold = 0

        for chunk in topChunks {
            switch chunk.id {
            case 101:
                let sys = parseSystem(chunk.payload, names: names)
                switches = sys.switches
                variables = sys.variables
            case 108:
                actors = parseActors(chunk.payload, names: names)
            case 109:
                let inv = parseInventory(chunk.payload, names: names)
                gold = inv.gold
                items = inv.items
            default:
                break
            }
        }

        return EasyRPGSaveData(
            url: url,
            gold: gold,
            actors: actors,
            items: items,
            switches: switches,
            variables: variables,
            rawTopChunks: topChunks,
            trailingBytes: trailing
        )
    }

    public static func serialize(_ save: EasyRPGSaveData) -> Data {
        var out: [UInt8] = []
        LCF.writeHeader("LcfSaveData", to: &out)

        var wrote101 = false
        var wrote108 = false
        var wrote109 = false

        for chunk in save.rawTopChunks {
            switch chunk.id {
            case 101:
                wrote101 = true
                LCF.writeChunk(id: 101, payload: patchSystem(chunk.payload, switches: save.switches, variables: save.variables), to: &out)
            case 108:
                wrote108 = true
                LCF.writeChunk(id: 108, payload: patchActors(chunk.payload, actors: save.actors), to: &out)
            case 109:
                wrote109 = true
                LCF.writeChunk(id: 109, payload: patchInventory(chunk.payload, gold: save.gold, items: save.items), to: &out)
            default:
                LCF.writeChunk(id: chunk.id, payload: chunk.payload, to: &out)
            }
        }
        if !wrote101 && (!save.switches.isEmpty || !save.variables.isEmpty) {
            LCF.writeChunk(id: 101, payload: patchSystem([], switches: save.switches, variables: save.variables), to: &out)
        }
        if !wrote108 && !save.actors.isEmpty {
            LCF.writeChunk(id: 108, payload: patchActors([], actors: save.actors), to: &out)
        }
        if !wrote109 && (save.gold != 0 || !save.items.isEmpty) {
            LCF.writeChunk(id: 109, payload: patchInventory([], gold: save.gold, items: save.items), to: &out)
        }
        out.append(0)
        if !save.trailingBytes.isEmpty {
            out.append(contentsOf: save.trailingBytes)
        }
        return Data(out)
    }

    public static func save(_ save: EasyRPGSaveData, running: Bool) throws {
        guard !running else {
            throw LCFError.invalid(L10n.string("请先关闭游戏，再修改存档。"))
        }
        let url = save.url
        guard url.resolvingSymlinksInPath().path == url.path else {
            throw LCFError.invalid(L10n.string("存档文件是符号链接，拒绝写入。"))
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            let bak = Backup.path(for: url)
            guard bak.resolvingSymlinksInPath().path == bak.path else {
                throw LCFError.invalid(L10n.string("存档备份路径是符号链接，拒绝写入。"))
            }
            // 不覆盖已有 .tsumigeya-bak，保留首次修改前的原始备份。
            if !fm.fileExists(atPath: bak.path) {
                try Data(contentsOf: url).write(to: bak, options: .atomic)
            }
        }
        let bytes = serialize(save)
        try bytes.write(to: url, options: .atomic)
    }

    // MARK: - 内部块解析与无损回写

    private static func readSubChunks(_ bytes: [UInt8]) -> [(id: Int, payload: [UInt8])] {
        var offset = 0
        var chunks: [(Int, [UInt8])] = []
        while offset < bytes.count {
            guard let c = try? LCF.readChunk(bytes, &offset) else { break }
            chunks.append((c.id, Array(bytes[c.range])))
        }
        return chunks
    }

    private static func readScalarInt(_ payload: [UInt8]) -> Int? {
        var off = 0
        return try? LCF.readInt(payload, &off)
    }

    private static func parseTitlePreview(_ data: Data) -> (name: String, level: Int, hp: Int)? {
        guard let (bytes, bodyStart) = try? LCF.open(data, expecting: "LcfSaveData") else { return nil }
        var offset = bodyStart
        while offset < bytes.count {
            guard let chunk = try? LCF.readChunk(bytes, &offset) else { break }
            if chunk.id == 100 {
                var name = ""
                var level = 0
                var hp = 0
                for (fid, p) in readSubChunks(Array(bytes[chunk.range])) {
                    switch fid {
                    case 11: name = LCF.decode(p)
                    case 12: level = readScalarInt(p) ?? 0
                    case 13: hp = readScalarInt(p) ?? 0
                    default: break
                    }
                }
                return (name, level, hp)
            }
        }
        return ("", 0, 0)
    }

    private static func parseSystem(_ payload: [UInt8], names: DatabaseNames) -> (switches: [EasyRPGSwitchEntry], variables: [EasyRPGVariableEntry]) {
        var swBytes: [UInt8] = []
        var varBytes: [UInt8] = []
        for (fid, p) in readSubChunks(payload) {
            if fid == 32 { swBytes = p }
            else if fid == 34 { varBytes = p }
        }
        let switches = swBytes.enumerated().map { idx, byte in
            let id = idx + 1
            return EasyRPGSwitchEntry(id: id, name: names.switches[id] ?? "", value: byte != 0)
        }
        var variables: [EasyRPGVariableEntry] = []
        let count = varBytes.count / 4
        variables.reserveCapacity(count)
        for i in 0..<count {
            let base = i * 4
            let raw = UInt32(varBytes[base])
                | (UInt32(varBytes[base + 1]) << 8)
                | (UInt32(varBytes[base + 2]) << 16)
                | (UInt32(varBytes[base + 3]) << 24)
            let id = i + 1
            variables.append(EasyRPGVariableEntry(id: id, name: names.variables[id] ?? "", value: Int32(bitPattern: raw)))
        }
        return (switches, variables)
    }

    private static func patchSystem(_ original: [UInt8], switches: [EasyRPGSwitchEntry], variables: [EasyRPGVariableEntry]) -> [UInt8] {
        var fields = readSubChunks(original)
        let swPayload = switches.map { UInt8($0.value ? 1 : 0) }
        var varPayload: [UInt8] = []
        varPayload.reserveCapacity(variables.count * 4)
        for entry in variables {
            let u = UInt32(bitPattern: entry.value)
            varPayload.append(UInt8(u & 0xFF))
            varPayload.append(UInt8((u >> 8) & 0xFF))
            varPayload.append(UInt8((u >> 16) & 0xFF))
            varPayload.append(UInt8((u >> 24) & 0xFF))
        }
        if !switches.isEmpty {
            upsertField(&fields, id: 31, payload: LCF.encodeInt(switches.count))
            upsertField(&fields, id: 32, payload: swPayload)
        }
        if !variables.isEmpty {
            upsertField(&fields, id: 33, payload: LCF.encodeInt(variables.count))
            upsertField(&fields, id: 34, payload: varPayload)
        }
        return serializeSubChunks(fields)
    }

    private static func parseActors(_ payload: [UInt8], names: DatabaseNames) -> [EasyRPGActorState] {
        var offset = 0
        guard let count = try? LCF.readInt(payload, &offset), count > 0, count < 10_000 else { return [] }
        var result: [EasyRPGActorState] = []
        for _ in 0..<count {
            guard let id = try? LCF.readInt(payload, &offset), offset < payload.count else { break }
            var actor = EasyRPGActorState(id: id, name: names.actors[id] ?? "")
            while offset < payload.count {
                guard let chunk = try? LCF.readChunk(payload, &offset) else { break }
                let p = Array(payload[chunk.range])
                switch chunk.id {
                case 1:
                    let decoded = LCF.decode(p)
                    if !decoded.isEmpty && decoded != "\u{0001}" { actor.name = decoded }
                case 31: actor.level = readScalarInt(p)
                case 32: actor.exp = readScalarInt(p)
                case 33: actor.attackMod = readScalarInt(p)
                case 34: actor.defenseMod = readScalarInt(p)
                case 35: actor.spiritMod = readScalarInt(p)
                case 36: actor.agilityMod = readScalarInt(p)
                case 71: actor.hp = readScalarInt(p)
                case 72: actor.mp = readScalarInt(p)
                default: break
                }
            }
            result.append(actor)
        }
        return result
    }

    private static func patchActors(_ original: [UInt8], actors: [EasyRPGActorState]) -> [UInt8] {
        let byID = Dictionary(uniqueKeysWithValues: actors.map { ($0.id, $0) })
        var offset = 0
        guard let count = try? LCF.readInt(original, &offset), count > 0, count < 10_000 else { return original }
        var out: [UInt8] = []
        LCF.writeInt(count, to: &out)
        for _ in 0..<count {
            guard let id = try? LCF.readInt(original, &offset), offset < original.count else { break }
            var fields: [(id: Int, payload: [UInt8])] = []
            while offset < original.count {
                guard let chunk = try? LCF.readChunk(original, &offset) else { break }
                fields.append((id: chunk.id, payload: Array(original[chunk.range])))
            }
            if let edited = byID[id] {
                if let level = edited.level { upsertField(&fields, id: 31, payload: LCF.encodeInt(level)) }
                if let exp = edited.exp { upsertField(&fields, id: 32, payload: LCF.encodeInt(exp)) }
                if let atk = edited.attackMod { upsertField(&fields, id: 33, payload: LCF.encodeInt(atk)) }
                if let def = edited.defenseMod { upsertField(&fields, id: 34, payload: LCF.encodeInt(def)) }
                if let spi = edited.spiritMod { upsertField(&fields, id: 35, payload: LCF.encodeInt(spi)) }
                if let agi = edited.agilityMod { upsertField(&fields, id: 36, payload: LCF.encodeInt(agi)) }
                if let hp = edited.hp { upsertField(&fields, id: 71, payload: LCF.encodeInt(hp)) }
                if let mp = edited.mp { upsertField(&fields, id: 72, payload: LCF.encodeInt(mp)) }
            }
            LCF.writeInt(id, to: &out)
            out.append(contentsOf: serializeSubChunks(fields))
        }
        return out
    }

    private static func parseInventory(_ payload: [UInt8], names: DatabaseNames) -> (gold: Int, items: [EasyRPGItemEntry]) {
        var gold = 0
        var idBytes: [UInt8] = []
        var countBytes: [UInt8] = []
        for (fid, p) in readSubChunks(payload) {
            switch fid {
            case 12: idBytes = p
            case 13: countBytes = p
            case 21: gold = readScalarInt(p) ?? 0
            default: break
            }
        }
        let itemCount = min(idBytes.count / 2, countBytes.count)
        var items: [EasyRPGItemEntry] = []
        items.reserveCapacity(itemCount)
        for i in 0..<itemCount {
            let itemID = Int(UInt16(idBytes[i * 2]) | (UInt16(idBytes[i * 2 + 1]) << 8))
            let qty = Int(countBytes[i])
            items.append(EasyRPGItemEntry(itemID: itemID, name: names.items[itemID] ?? "", count: qty))
        }
        return (gold, items)
    }

    private static func patchInventory(_ original: [UInt8], gold: Int, items: [EasyRPGItemEntry]) -> [UInt8] {
        var fields = readSubChunks(original)
        let activeItems = items.filter { $0.count > 0 }
        var idBytes: [UInt8] = []
        var countBytes: [UInt8] = []
        idBytes.reserveCapacity(activeItems.count * 2)
        countBytes.reserveCapacity(activeItems.count)
        for item in activeItems {
            let u = UInt16(clamping: item.itemID)
            idBytes.append(UInt8(u & 0xFF))
            idBytes.append(UInt8((u >> 8) & 0xFF))
            countBytes.append(UInt8(clamping: min(item.count, 99)))
        }
        upsertField(&fields, id: 11, payload: LCF.encodeInt(activeItems.count))
        upsertField(&fields, id: 12, payload: idBytes)
        upsertField(&fields, id: 13, payload: countBytes)
        upsertField(&fields, id: 21, payload: LCF.encodeInt(max(0, gold)))
        return serializeSubChunks(fields)
    }

    private static func upsertField(_ fields: inout [(id: Int, payload: [UInt8])], id: Int, payload: [UInt8]) {
        if let idx = fields.firstIndex(where: { $0.id == id }) {
            fields[idx] = (id, payload)
        } else {
            fields.append((id, payload))
        }
    }

    private static func serializeSubChunks(_ fields: [(id: Int, payload: [UInt8])]) -> [UInt8] {
        var out: [UInt8] = []
        for (id, payload) in fields {
            LCF.writeChunk(id: id, payload: payload, to: &out)
        }
        out.append(0)
        return out
    }
}
