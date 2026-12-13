// 纯 Swift Electron ASAR 只读解析与安全解包器（兼容 macOS / iOS）。
// 格式遵循 Chromium Pickle 头 + UTF-8 JSON 目录树 + 连续文件体；写盘前全量校验路径安全与偏移边界。
import Foundation

public enum AsarError: Error, LocalizedError, Sendable, Equatable {
    case invalidHeader(String)
    case unsafePath(String)
    case entryNotFound(String)
    case limitExceeded(String)
    case ioFailed(String)

    public var message: String {
        switch self {
        case .invalidHeader(let detail):
            return String(format: L10n.string("无效的 ASAR 归档：%@"), detail)
        case .unsafePath(let path):
            return String(format: L10n.string("ASAR 归档包含不安全路径：%@"), path)
        case .entryNotFound(let path):
            return String(format: L10n.string("ASAR 归档中找不到文件：%@"), path)
        case .limitExceeded(let detail):
            return String(format: L10n.string("ASAR 归档超出安全限制：%@"), detail)
        case .ioFailed(let detail):
            return String(format: L10n.string("ASAR 文件读写失败：%@"), detail)
        }
    }

    public var errorDescription: String? { message }
}

public struct AsarEntry: Sendable, Equatable {
    public let path: String
    public let size: Int
    public let offset: Int
    public let isUnpacked: Bool
    public let isDirectory: Bool
    public let isSymlink: Bool

    public init(
        path: String,
        size: Int,
        offset: Int,
        isUnpacked: Bool = false,
        isDirectory: Bool = false,
        isSymlink: Bool = false
    ) {
        self.path = path
        self.size = size
        self.offset = offset
        self.isUnpacked = isUnpacked
        self.isDirectory = isDirectory
        self.isSymlink = isSymlink
    }
}

public struct AsarArchive: Sendable, Equatable {
    public static let maxHeaderBytes = 64 * 1024 * 1024
    public static let maxEntryCount = 100_000
    public static let maxSingleFileBytes = 512 * 1024 * 1024
    public static let maxNestingDepth = 64

    public let dataOffset: Int
    public let entries: [AsarEntry]

    private let fileIndex: [String: AsarEntry]

    public init(dataOffset: Int, entries: [AsarEntry]) {
        self.dataOffset = dataOffset
        self.entries = entries
        var map: [String: AsarEntry] = [:]
        map.reserveCapacity(entries.count)
        for entry in entries where !entry.isDirectory && !entry.isSymlink {
            map[entry.path] = entry
        }
        self.fileIndex = map
    }

    // MARK: - 探测与解析

    /// 在游戏根目录中定位常见 Electron `app.asar` 位置（不跟随符号链接）。
    public static func locateAppAsar(in root: URL, fileManager: FileManager = .default) -> URL? {
        let candidates = [
            "resources/app.asar",
            "Contents/Resources/app.asar",
            "app.asar",
        ]
        let canonicalRoot = root.resolvingSymlinksInPath().path
        for rel in candidates {
            let candidate = root.appendingPathComponent(rel)
            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: candidate.path, isDirectory: &isDir), !isDir.boolValue else {
                continue
            }
            let resolved = candidate.resolvingSymlinksInPath().path
            if resolved == canonicalRoot || resolved.hasPrefix(canonicalRoot + "/") {
                return candidate
            }
        }
        return nil
    }

    /// 判断归档内是否包含 TyranoScript 核心入口脚本。
    public var isTyranoArchive: Bool {
        entry(for: "tyrano/plugins/kag/kag.js") != nil || entry(for: "tyrano/kag/kag.js") != nil
    }

    public static func inspect(at url: URL) throws -> AsarArchive {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw AsarError.ioFailed(error.localizedDescription)
        }
        return try inspect(data)
    }

    public static func inspect(_ data: Data) throws -> AsarArchive {
        guard data.count >= 16 else {
            throw AsarError.invalidHeader("文件长度不足 16 字节")
        }

        let outerSize = readUInt32LE(data, at: 0)
        let headerSize = readUInt32LE(data, at: 4)
        let innerPayloadSize = readUInt32LE(data, at: 8)
        let jsonSize = readUInt32LE(data, at: 12)

        guard outerSize == 4 else {
            throw AsarError.invalidHeader("外层 Pickle 大小异常")
        }
        guard headerSize >= 8, Int(headerSize) <= maxHeaderBytes else {
            throw AsarError.invalidHeader("头部长度异常")
        }
        let dataOffset = 8 + Int(headerSize)
        guard dataOffset <= data.count else {
            throw AsarError.invalidHeader("头部超出文件末尾")
        }
        guard innerPayloadSize >= 4,
              jsonSize > 0,
              16 + Int(jsonSize) <= dataOffset else {
            throw AsarError.invalidHeader("JSON 头部长度越界")
        }

        let jsonData = data.subdata(in: 16..<(16 + Int(jsonSize)))
        let rootObject: JSONValue
        do {
            rootObject = try JSONDecoder().decode(JSONValue.self, from: jsonData)
        } catch {
            throw AsarError.invalidHeader("JSON 目录树解析失败")
        }

        guard let rootDict = rootObject.objectValue,
              let filesDict = rootDict["files"]?.objectValue else {
            throw AsarError.invalidHeader("缺少顶层 files 字段")
        }

        var entries: [AsarEntry] = []
        try walkDirectory(
            filesDict,
            prefix: "",
            depth: 0,
            dataOffset: dataOffset,
            totalBytes: data.count,
            into: &entries
        )
        return AsarArchive(dataOffset: dataOffset, entries: entries)
    }

    // MARK: - 读取与解包

    public func entry(for path: String) -> AsarEntry? {
        let normalized = Self.normalizePath(path)
        return fileIndex[normalized]
    }

    public func readFile(_ path: String, from data: Data) throws -> Data {
        let normalized = Self.normalizePath(path)
        guard let entry = fileIndex[normalized] else {
            throw AsarError.entryNotFound(path)
        }
        return try readEntry(entry, from: data)
    }

    public func readFile(_ path: String, fromArchive url: URL) throws -> Data {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw AsarError.ioFailed(error.localizedDescription)
        }
        return try readFile(path, from: data)
    }

    public func readEntry(_ entry: AsarEntry, from data: Data) throws -> Data {
        guard !entry.isDirectory, !entry.isSymlink, !entry.isUnpacked else {
            throw AsarError.entryNotFound(entry.path)
        }
        guard entry.size >= 0, entry.size <= Self.maxSingleFileBytes else {
            throw AsarError.limitExceeded(entry.path)
        }
        let start = dataOffset + entry.offset
        let end = start + entry.size
        guard start >= dataOffset, end >= start, end <= data.count else {
            throw AsarError.invalidHeader("文件偏移越界：\(entry.path)")
        }
        return data.subdata(in: start..<end)
    }

    /// 安全解包全部归档文件到目标目录；跳过符号链接与 unpacked 外部引用，返回写入的文件数。
    @discardableResult
    public static func extract(
        archive url: URL,
        to destination: URL,
        fileManager: FileManager = .default
    ) throws -> Int {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw AsarError.ioFailed(error.localizedDescription)
        }
        let archive = try inspect(data)

        // 先全量校验路径安全，确保动盘前无路径穿越。
        for entry in archive.entries {
            do {
                try Extract.assertSafeEntry(entry.path)
            } catch {
                throw AsarError.unsafePath(entry.path)
            }
        }

        let destURL = destination.standardizedFileURL
        do {
            try fileManager.createDirectory(at: destURL, withIntermediateDirectories: true)
        } catch {
            throw AsarError.ioFailed(error.localizedDescription)
        }
        let resolvedDest = destURL.resolvingSymlinksInPath().path

        var written = 0
        for entry in archive.entries {
            if entry.isSymlink || entry.isUnpacked { continue }
            let targetURL = destURL.appendingPathComponent(entry.path).standardizedFileURL
            let resolvedParent = targetURL.deletingLastPathComponent().resolvingSymlinksInPath().path
            if resolvedParent != resolvedDest && !resolvedParent.hasPrefix(resolvedDest + "/") {
                throw AsarError.unsafePath(entry.path)
            }

            if entry.isDirectory {
                do {
                    try fileManager.createDirectory(at: targetURL, withIntermediateDirectories: true)
                } catch {
                    throw AsarError.ioFailed(error.localizedDescription)
                }
                continue
            }

            let payload = try archive.readEntry(entry, from: data)
            do {
                try fileManager.createDirectory(
                    at: targetURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try payload.write(to: targetURL, options: .atomic)
                written += 1
            } catch {
                throw AsarError.ioFailed(error.localizedDescription)
            }
        }
        return written
    }

    // MARK: - 打包（供单测与工具复用）

    public static func pack(files: [(path: String, data: Data)]) throws -> Data {
        var tree: [String: Any] = [:]
        var body = Data()
        for (rawPath, payload) in files {
            let normalized = normalizePath(rawPath)
            do {
                try Extract.assertSafeEntry(normalized)
            } catch {
                throw AsarError.unsafePath(rawPath)
            }
            let parts = normalized.split(separator: "/").map(String.init)
            insertNode(
                into: &tree,
                parts: parts[...],
                leaf: ["size": payload.count, "offset": "\(body.count)"]
            )
            body.append(payload)
        }

        let headerObj: [String: Any] = ["files": tree]
        let jsonData = try JSONSerialization.data(withJSONObject: headerObj, options: [.sortedKeys])
        let alignedJsonLen = (jsonData.count + 3) & ~3
        let paddingLen = alignedJsonLen - jsonData.count
        let innerPayloadSize = UInt32(4 + alignedJsonLen)
        let headerSize = UInt32(4 + Int(innerPayloadSize))

        var out = Data()
        appendUInt32LE(4, to: &out)
        appendUInt32LE(headerSize, to: &out)
        appendUInt32LE(innerPayloadSize, to: &out)
        appendUInt32LE(UInt32(jsonData.count), to: &out)
        out.append(jsonData)
        if paddingLen > 0 {
            out.append(Data(repeating: 0, count: paddingLen))
        }
        out.append(body)
        return out
    }

    // MARK: - 内部辅助

    private static func walkDirectory(
        _ files: [String: JSONValue],
        prefix: String,
        depth: Int,
        dataOffset: Int,
        totalBytes: Int,
        into entries: inout [AsarEntry]
    ) throws {
        guard depth <= maxNestingDepth else {
            throw AsarError.limitExceeded("目录嵌套超过 \(maxNestingDepth) 层")
        }
        for name in files.keys.sorted() {
            guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), name != ".", name != ".." else {
                throw AsarError.unsafePath(prefix.isEmpty ? name : "\(prefix)/\(name)")
            }
            let path = prefix.isEmpty ? name : "\(prefix)/\(name)"
            do {
                try Extract.assertSafeEntry(path)
            } catch {
                throw AsarError.unsafePath(path)
            }

            guard let node = files[name]?.objectValue else {
                throw AsarError.invalidHeader("条目格式异常：\(path)")
            }

            entries.reserveCapacity(min(maxEntryCount, entries.count + 1))
            guard entries.count < maxEntryCount else {
                throw AsarError.limitExceeded("条目数量超过 \(maxEntryCount)")
            }

            if let subFiles = node["files"]?.objectValue {
                entries.append(AsarEntry(path: path, size: 0, offset: 0, isDirectory: true))
                try walkDirectory(
                    subFiles,
                    prefix: path,
                    depth: depth + 1,
                    dataOffset: dataOffset,
                    totalBytes: totalBytes,
                    into: &entries
                )
            } else if node["link"] != nil {
                entries.append(AsarEntry(path: path, size: 0, offset: 0, isSymlink: true))
            } else {
                let isUnpacked = node["unpacked"]?.boolValue ?? false
                let size = parseNonNegativeInt(node["size"]) ?? 0
                guard size >= 0, size <= maxSingleFileBytes else {
                    throw AsarError.limitExceeded(path)
                }
                if isUnpacked {
                    entries.append(AsarEntry(path: path, size: size, offset: 0, isUnpacked: true))
                } else {
                    guard let offset = parseNonNegativeInt(node["offset"]) else {
                        throw AsarError.invalidHeader("缺少有效 offset：\(path)")
                    }
                    let start = dataOffset + offset
                    let end = start + size
                    guard start >= dataOffset, end >= start, end <= totalBytes else {
                        throw AsarError.invalidHeader("文件偏移越界：\(path)")
                    }
                    entries.append(AsarEntry(path: path, size: size, offset: offset))
                }
            }
        }
    }

    private static func parseNonNegativeInt(_ value: JSONValue?) -> Int? {
        guard let value else { return nil }
        if let i = value.intValue, i >= 0 { return i }
        if let s = value.stringValue, let i = Int(s), i >= 0 { return i }
        return nil
    }

    private static func normalizePath(_ path: String) -> String {
        var result = path.replacingOccurrences(of: "\\", with: "/")
        while result.hasPrefix("/") { result.removeFirst() }
        while result.hasPrefix("./") { result.removeFirst(2) }
        return result
    }

    private static func insertNode(into dict: inout [String: Any], parts: ArraySlice<String>, leaf: [String: Any]) {
        guard let head = parts.first else { return }
        if parts.count == 1 {
            dict[head] = leaf
            return
        }
        var sub = (dict[head] as? [String: Any]) ?? [:]
        var subFiles = (sub["files"] as? [String: Any]) ?? [:]
        insertNode(into: &subFiles, parts: parts.dropFirst(), leaf: leaf)
        sub["files"] = subFiles
        dict[head] = sub
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1]) << 8
        let b2 = UInt32(data[offset + 2]) << 16
        let b3 = UInt32(data[offset + 3]) << 24
        return b0 | b1 | b2 | b3
    }

    private static func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }
}
