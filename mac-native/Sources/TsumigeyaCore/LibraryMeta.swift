// library-meta.json 读写：数字键为游戏元数据，非数字键含 categories/assignments，写回须原样保留且不覆盖损坏文件。
import Foundation

/// `library-meta.json` 的完整形态。
public struct LibraryMeta: Sendable {
    /// 分类定义（`[slug: CategoryDef]`）。
    public var categories: CategoryDefs
    /// 分类归属（`[gameId: [categoryId]]`）。
    public var assignments: CategoryAssignments

    public init(
        categories: CategoryDefs = [:],
        assignments: CategoryAssignments = [:]
    ) {
        self.categories = categories
        self.assignments = assignments
    }
}

public enum LibraryMetaStore {

    /// 文件名。
    public static let fileName = "library-meta.json"

    /// 读。
    ///
    /// 按「键是纯数字」过滤游戏条目，`categories` / `assignments` 单独取出：整个文件先解成
    /// `[String: JSONValue]`，数字键当游戏，那两个键当分类。
    ///
    /// - Returns: 分类数据 + 原始顶层字典（写回时要原样带回）
    public static func load(
        dataDir: String, fileManager: FileManager = .default
    ) -> (meta: LibraryMeta, raw: [String: JSONValue]) {
        let url = URL(fileURLWithPath: dataDir).appendingPathComponent(fileName)

        guard let data = fileManager.contents(atPath: url.path), !data.isEmpty else {
            return (LibraryMeta(), [:])
        }

        guard let raw = try? JSONDecoder().decode([String: JSONValue].self, from: data) else {
            // 只读展示可降级为空；写入路径会重新严格读盘并拒绝覆盖坏原件。
            return (LibraryMeta(), [:])
        }

        return (decode(raw), raw)
    }

    public static func decode(_ raw: [String: JSONValue]) -> LibraryMeta {
        var categories: CategoryDefs = [:]
        if let obj = raw["categories"]?.objectValue {
            for (id, value) in obj {
                guard let def = value.objectValue,
                      let name = def["name"]?.stringValue else { continue }
                categories[id] = CategoryDef(
                    name: name, order: def["order"]?.intValue ?? 0,
                    sourceWorkType: def["sourceWorkType"]?.stringValue)
            }
        }

        var assignments: CategoryAssignments = [:]
        if let obj = raw["assignments"]?.objectValue {
            for (gameId, value) in obj {
                guard let ids = value.arrayValue else { continue }
                let list = ids.compactMap { $0.stringValue }
                if !list.isEmpty { assignments[gameId] = list }
            }
        }

        return LibraryMeta(categories: categories, assignments: assignments)
    }

    /// 只保存分类（保留其他所有顶层键）。
    ///
    /// raw 里除 categories/assignments 之外的内容必须原样写回，包括每个游戏的 DLsite
    /// 元数据；漏了这一步等于用户改个分类名就把元数据全抹掉。
    ///
    /// - Returns: 错误描述（成功时 nil）
    public static func saveCategories(
        _ meta: LibraryMeta,
        dataDir: String,
        raw: [String: JSONValue],
        fileManager: FileManager = .default
    ) -> String? {
        GameMetaStore.mutationLock.lock()
        defer { GameMetaStore.mutationLock.unlock() }
        var updated: [String: JSONValue]
        do {
            updated = try GameMetaStore.readRawForUpdate(
                dataDir: dataDir, fileManager: fileManager)
        } catch { return error.localizedDescription }
        // 磁盘上的元数据可能在分类面板打开后刷新过，不能写回旧快照。
        let url = URL(fileURLWithPath: dataDir).appendingPathComponent(fileName)
        if !fileManager.fileExists(atPath: url.path) { updated = raw }
        updated = applying(meta, to: updated)

        return JSONStore.save(JSONValue.object(updated), to: url, fileManager: fileManager)
    }
    static func applying(_ meta: LibraryMeta, to raw: [String: JSONValue]) -> [String: JSONValue] {
        var raw = raw
        let oldCategories = raw["categories"]?.objectValue ?? [:]

        // 分类定义
        var catObj: [String: JSONValue] = [:]
        for (id, def) in meta.categories {
            var fields = oldCategories[id]?.objectValue ?? [:]
            fields["name"] = .string(def.name)
            fields["order"] = .int(def.order)
            fields["sourceWorkType"] = def.sourceWorkType.map(JSONValue.string)
            catObj[id] = .object(fields)
        }
        raw["categories"] = catObj.isEmpty ? .null : .object(catObj)

        // 归属
        var assignObj: [String: JSONValue] = [:]
        for (gameId, ids) in meta.assignments where !ids.isEmpty {
            assignObj[gameId] = .array(ids.map { .string($0) })
        }
        raw["assignments"] = assignObj.isEmpty ? .null : .object(assignObj)

        return raw
    }

}
