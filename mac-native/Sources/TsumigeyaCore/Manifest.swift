// manifest 读取 + gameArgs 缺省值合并。
// 只写用户存过的值会漏掉 schema 默认值，`preloadScript` 就在其中：缺了它 Ruby 侧加载不到
// kawariki 预载脚本提供的 Windows API 兼容层（kernel32），游戏直接起不来。
// 合并语义四条：
// ① 只补缺、不覆盖：判据是键在不在，不能用 `??` 判空（已存值可能是 false / '' / 0）。
// ② 未知键原样保留：那是用户磁盘上的数据，启动只读认识的键。
// ③ `multi-version` 不补默认值：默认空串会拼出不存在的版本目录，真实目录交给版本修正探测。
// ④ `changed` 只表示真的补了东西，调用方据此决定是否落盘。
// 占位符（如 `<dataDir>`）随默认值一起合并进 gameArgs，再由 `expandPlaceholders` 在运行期替换：
// manifest 属于引擎定义，数据目录属于本机安装。
import Foundation

// MARK: - manifest 模型

/// manifest 里的一个参数定义。
public struct GameArgDef: Sendable, Equatable {
    /// `boolean` / `text` / `int` / `float` / `dropdown` / `select` / `multi-version` / `array`
    public var type: String?
    public var label: String?
    /// 默认值。`nil` = schema 没写默认值 → 不猜。
    public var defaultValue: JSONValue?
    /// `dropdown` 的固定选项。空选项要回落成 text，否则下拉点了没东西可选。
    public var options: [String]?

    public init(
        type: String? = nil, label: String? = nil,
        defaultValue: JSONValue? = nil, options: [String]? = nil
    ) {
        self.type = type
        self.label = label
        self.defaultValue = defaultValue
        self.options = options
    }
}

/// 本地 manifest（`<dataDir>/modules/<引擎>/manifest.json`）。
public struct Manifest: Sendable {
    public var name: String
    public var version: String
    public var autodetect: DetectRule?
    /// 参数 schema（含默认值，补缺省值的来源）。
    public var gameArgs: [String: GameArgDef]
    /// 参数名的声明顺序（= manifest 里写的顺序）。Swift 字典不保序，按字母序会把
    /// `rgssVersion` 排到 `fullscreen` 前面，表单顺序与作者写的顺序不符。
    public var gameArgOrder: [String]
    /// 依赖表，顺序有意义：安装时进度条先动主二进制，所以要单独保留有序名字列表
    /// （字典遍历顺序不稳定）。
    public var dependencyOrder: [String]
    /// 依赖规格（名字 → 规格）。
    public var dependencies: [String: DependencySpec]

    public init(
        name: String, version: String, autodetect: DetectRule?,
        gameArgs: [String: GameArgDef] = [:],
        gameArgOrder: [String] = [],
        dependencyOrder: [String] = [],
        dependencies: [String: DependencySpec] = [:]
    ) {
        self.name = name
        self.version = version
        self.autodetect = autodetect
        self.gameArgs = gameArgs
        self.gameArgOrder = gameArgOrder.isEmpty ? gameArgs.keys.sorted() : gameArgOrder
        self.dependencyOrder = dependencyOrder
        self.dependencies = dependencies
    }

    /// 按声明顺序排好的依赖列表（安装用）。
    public var orderedDependencies: [(name: String, spec: DependencySpec)] {
        dependencyOrder.compactMap { name in
            guard let spec = dependencies[name] else { return nil }
            return (name, spec)
        }
    }

    /// 按声明顺序排好的参数列表（编辑页表单用）。用 `gameArgOrder` 而非字典 keys；
    /// schema 里有、order 里没有的追加到末尾，不能静默丢掉（丢掉等于参数从界面消失）。
    public var orderedGameArgs: [(name: String, def: GameArgDef)] {
        var result = gameArgOrder.compactMap { name -> (String, GameArgDef)? in
            guard let def = gameArgs[name] else { return nil }
            return (name, def)
        }
        // 兜住漏在 order 里的
        let covered = Set(result.map(\.0))
        for (name, def) in gameArgs.sorted(by: { $0.key < $1.key })
        where !covered.contains(name) {
            result.append((name, def))
        }
        return result
    }
}

extension Manifest: Codable {
    private enum Keys: String, CaseIterable {
        case name, version, description, author, license, autodetect, gameArgs, dependencies
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyCodingKey.self)
        self.name = (try? c.decode(String.self, forKey: AnyCodingKey("name"))) ?? ""
        self.version = (try? c.decode(String.self, forKey: AnyCodingKey("version"))) ?? ""

        // autodetect：manifest 里可能是 {extensions, files, all_required} 或 {extension}
        var rule: DetectRule?
        if let raw = try? c.decode([String: JSONValue].self, forKey: AnyCodingKey("autodetect")) {
            rule = DetectRule(
                extensions: raw["extensions"]?.arrayValue?.compactMap { $0.stringValue },
                extension_: raw["extension"]?.stringValue,
                files: raw["files"]?.arrayValue?.compactMap { $0.stringValue },
                allRequired: raw["all_required"]?.boolValue
            )
        }
        self.autodetect = rule

        // gameArgs 形状是 { name: { type, label, default, options } }。
        // order 取 `keyedContainer.allKeys`：`[String: JSONValue]` 解码不保序，而 allKeys 是文件里的
        // 原始顺序，同一份文件两次解码稳定。
        var args: [String: GameArgDef] = [:]
        var argOrder: [String] = []
        if let keyed = try? c.nestedContainer(
            keyedBy: AnyCodingKey.self, forKey: AnyCodingKey("gameArgs")) {
            for key in keyed.allKeys {
                guard let obj = try? keyed.decode([String: JSONValue].self, forKey: key) else {
                    continue
                }
                args[key.stringValue] = GameArgDef(
                    type: obj["type"]?.stringValue,
                    label: obj["label"]?.stringValue,
                    defaultValue: obj["default"],
                    options: obj["options"]?.arrayValue?.compactMap { $0.stringValue }
                )
                argOrder.append(key.stringValue)
            }
        }
        self.gameArgs = args
        self.gameArgOrder = argOrder

        // dependencies 形状是 { name: { arch: {link, unzip}, optional, keepSingleDir } }。
        // dependencyOrder 用同一份原始键序；manifest 是生成物，键序即 registry 的声明顺序。
        var deps: [String: DependencySpec] = [:]
        var order: [String] = []
        if let raw = try? c.decode([String: JSONValue].self, forKey: AnyCodingKey("dependencies")) {
            for key in c.allKeys where key.stringValue == "dependencies" {
                _ = key
            }
            for (name, value) in raw {
                guard let obj = value.objectValue else { continue }
                // 这个 value 里除了架构键，还可能混着 `optional` / `keepSingleDir` 这类元字段
                var builds: [String: DependencyBuild] = [:]
                for (archKey, archValue) in obj {
                    guard let archObj = archValue.objectValue,
                          let link = archObj["link"]?.stringValue else {
                        continue   // 不是架构键（可能是 optional / keepSingleDir）
                    }
                    builds[archKey] = DependencyBuild(
                        link: link,
                        unzip: archObj["unzip"]?.boolValue == true, sha256: archObj["sha256"]?.stringValue)
                }
                guard !builds.isEmpty else { continue }
                deps[name] = DependencySpec(
                    builds: builds,
                    optional: obj["optional"]?.boolValue == true,
                    // 默认保留单层目录，只有显式 false 才拍平
                    keepSingleDir: obj["keepSingleDir"]?.boolValue != false)
                order.append(name)
            }
        }
        self.dependencies = deps
        self.dependencyOrder = order
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AnyCodingKey.self)
        try c.encode(name, forKey: AnyCodingKey("name"))
        try c.encode(version, forKey: AnyCodingKey("version"))
    }
}

// MARK: - 读取

public enum ManifestStore {

    /// 读某个引擎的本地 manifest。
    ///
    /// - Returns: `nil` = 没装（目录里没有 manifest.json）。
    public static func load(
        dataDir: String, engine: String, fileManager: FileManager = .default
    ) -> Manifest? {
        let path = manifestPath(dataDir: dataDir, engine: engine)
        guard let data = fileManager.contents(atPath: path), !data.isEmpty else {
            if WineRuntime.canonicalEngine(engine) == "wine", let definition = EngineRegistry.find(folder: "wine"),
               let data = try? JSONStore.defaultEncoder.encode(JSONValue.object(EngineDependencies.buildManifest(for: definition))) {
                return try? JSONDecoder().decode(Manifest.self, from: data)
            }
            return nil
        }
        guard let decoded = try? JSONDecoder().decode(Manifest.self, from: data) else {
            return nil
        }
        return mergeBuiltInSchema(decoded, engine: engine)
    }

    /// 把新版内置 schema 里新增的参数补进旧版磁盘 manifest（只在内存中合并，不改写磁盘、不覆盖已有键），
    /// 让已装引擎的用户无需重装也能直接看到新增性能开关（如 mkxp-z 的 Metal/YJIT/帧率显示）。
    private static func mergeBuiltInSchema(_ manifest: Manifest, engine: String) -> Manifest {
        let builtIn = EngineDependencies.argumentSchema(for: engine)
        guard !builtIn.isEmpty else { return manifest }

        var merged = manifest
        let orderedKeys: [String] = engine == "mkxpz"
            ? EngineDependencies.mkxpzArgOrder + builtIn.keys.sorted().filter { !EngineDependencies.mkxpzArgOrder.contains($0) }
            : builtIn.keys.sorted()

        var addedKeys: [String] = []
        for key in orderedKeys where merged.gameArgs[key] == nil {
            guard let obj = builtIn[key]?.objectValue else { continue }
            merged.gameArgs[key] = GameArgDef(
                type: obj["type"]?.stringValue,
                label: obj["label"]?.stringValue,
                defaultValue: obj["default"],
                options: obj["options"]?.arrayValue?.compactMap { $0.stringValue }
            )
            addedKeys.append(key)
        }
        guard !addedKeys.isEmpty else { return manifest }

        if engine == "mkxpz", let vsyncIndex = merged.gameArgOrder.firstIndex(of: "vsync") {
            let perfKeys = addedKeys.filter {
                ["preferMetalRenderer", "YJITEnable", "syncToRefreshrate", "frameSkip", "displayFPS"].contains($0)
            }
            let otherKeys = addedKeys.filter { !perfKeys.contains($0) }
            merged.gameArgOrder.insert(contentsOf: perfKeys, at: vsyncIndex + 1)
            merged.gameArgOrder.append(contentsOf: otherKeys)
        } else {
            merged.gameArgOrder.append(contentsOf: addedKeys)
        }
        return merged
    }

    /// manifest 路径。
    public static func manifestPath(dataDir: String, engine: String) -> String {
        (BinaryPaths.moduleDir(dataDir, engine) as NSString)
            .appendingPathComponent("manifest.json")
    }

    /// 列出已装的引擎（modules 下每个目录里都有 manifest.json）。
    public static func installedEngines(
        dataDir: String, fileManager: FileManager = .default
    ) -> [String] {
        let modulesDir = (dataDir as NSString).appendingPathComponent(BinaryPaths.modulesDirName)
        guard let entries = try? fileManager.contentsOfDirectory(atPath: modulesDir) else {
            return []
        }
        return entries.filter { name in
            var isDir: ObjCBool = false
            let path = (modulesDir as NSString).appendingPathComponent(name)
            guard fileManager.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
                return false
            }
            return fileManager.fileExists(
                atPath: (path as NSString).appendingPathComponent("manifest.json"))
        }.sorted()
    }
}

// MARK: - gameArgs 合并

public enum GameArgs {

    /// 按 schema 给 gameArgs 补缺省值（`reconcileGameArgs` 的等价物）。
    ///
    /// 四条语义见文件头 ①②③④。
    public static func reconcile(
        current: [String: JSONValue], schema: [String: GameArgDef]?
    ) -> (merged: [String: JSONValue], changed: Bool) {
        var merged = current
        guard let schema else { return (merged, false) }

        var changed = false
        for (key, def) in schema {
            // ③ multi-version 不补默认值
            if def.type == "multi-version" { continue }
            // ① 只补缺、不覆盖（判据是「键在不在」，不是值是否为空）
            if merged[key] != nil { continue }
            // schema 没写默认值 → 不猜
            guard let defaultValue = def.defaultValue else { continue }
            // 深拷贝默认值（避免多个游戏共享同一个数组对象）
            merged[key] = clone(defaultValue)
            changed = true
        }
        return (merged, changed)
    }

    /// 展开 `<dataDir>` 占位符。manifest 的默认值带占位符（如 preloadScript），
    /// 只能在运行期展开：manifest 属于引擎定义，数据目录属于本机安装。
    public static func expandPlaceholders(
        _ gameArgs: [String: JSONValue], dataDir: String
    ) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        for (key, value) in gameArgs {
            out[key] = expandValue(value, dataDir: dataDir)
        }
        return out
    }

    private static func expandValue(_ value: JSONValue, dataDir: String) -> JSONValue {
        switch value {
        case .string(let s):
            return .string(s.replacingOccurrences(of: "<dataDir>", with: dataDir))
        case .array(let items):
            return .array(items.map { expandValue($0, dataDir: dataDir) })
        case .object(let obj):
            var out: [String: JSONValue] = [:]
            for (k, v) in obj { out[k] = expandValue(v, dataDir: dataDir) }
            return .object(out)
        default:
            return value
        }
    }

    /// 深拷贝（数组/对象递归）。默认值里有数组（mkxpz 的 `RTP` / `preloadScript` / `fontSub`），
    /// 直接赋值会让多个游戏共享同一个数组对象，改一个另一个跟着变。
    private static func clone(_ value: JSONValue) -> JSONValue {
        switch value {
        case .array(let items): return .array(items.map(clone))
        case .object(let obj):
            var out: [String: JSONValue] = [:]
            for (k, v) in obj { out[k] = clone(v) }
            return .object(out)
        default: return value
        }
    }

    /// 启动前的完整流程：读 manifest → 补默认值 → 展开占位符。
    /// 顺序固定：先 merge（把带占位符的默认值补进来）再 expand（换成真实路径）。
    public static func prepare(
        userArgs: [String: JSONValue]?, dataDir: String, engine: String,
        fileManager: FileManager = .default
    ) -> [String: JSONValue] {
        let manifest = ManifestStore.load(
            dataDir: dataDir, engine: engine, fileManager: fileManager)

        // ① 补缺省值（用的还是带占位符的原始默认值）
        let (merged, _) = reconcile(current: userArgs ?? [:], schema: manifest?.gameArgs)

        // ② 展开占位符（现在默认值已经在 merged 里了）
        return expandPlaceholders(merged, dataDir: dataDir)
    }
}
