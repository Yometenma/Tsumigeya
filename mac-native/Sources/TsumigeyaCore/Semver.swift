// 版本号比较（semver §11）。
// 剥前导 `v`：`v0.106.1` 与 `0.106.1` 相等，nwjs 的依赖名带 v 而 manifest 的 version 不带。
// 位数不等时补 0：`1.2` == `1.2.0`，上游 manifest 里两种写法都有。
// 数字段排在字符串段之上，这就是「1.0.0 > 1.0.0-beta.1」成立的原因。
// 不比较 build metadata（semver 规定它不参与排序）；不做合法性校验：manifest 的 version 可能是任意字符串，
// 比大小是尽力而为，抛错会让整个版本排序因为一个脏字段而失败。
import Foundation

// MARK: - 解析

/// 拆开后的版本号：核心段 + 预发布段。`pre == nil` 表示正式版，这是区分正式版与预发布的唯一信号。
public struct ParsedVersion: Sendable, Equatable {
    /// 核心段（`.` 分隔），每段是「数字或字符串」。空串按 0。
    public var core: [VersionIdentifier]
    public var pre: [VersionIdentifier]?

    public init(core: [VersionIdentifier], pre: [VersionIdentifier]? = nil) {
        self.core = core
        self.pre = pre
    }
}

/// 一个版本段：要么是数字，要么是字符串。`compareIdentifier` 的三条规则全靠这个区分。
public enum VersionIdentifier: Sendable, Equatable {
    case number(Int)
    case text(String)

    /// 纯数字（且非空）→ 数字；其余原样保留成字符串。
    ///
    /// 空串 → 数字 0（`1..2` 这种脏值不炸）。
    /// 前导零按数值（`01` == `1`）—— 与上游 `Number(raw)` 一致。
    public init(_ raw: String) {
        if raw.isEmpty {
            self = .number(0)
        } else if raw.allSatisfy({ $0.isASCII && $0.isNumber }) {
            // 用 `Int(raw)` 而不是 `Double`：版本段不会有小数，Int 不丢精度。装不下的超长数字退化成 0。
            self = .number(Int(raw) ?? 0)
        } else {
            self = .text(raw)
        }
    }

    /// 给测试与排障看的原样描述。
    public var displayValue: String {
        switch self {
        case .number(let n): return "\(n)"
        case .text(let t): return t
        }
    }
}

public enum Semver {

    /// 剥前导 `v` / `V` 并 trim。只剥开头一个（上游用 `^[vV]`，不是 `^[vV]+`），
    /// 所以 `vv1.0` 会被当成字符串段参与比较。
    public static func normalize(_ value: String?) -> String {
        var text = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") {
            text.removeFirst()
            // 上游剥完还会 trim 一次（`' v 1.4.4 '` 这种脏输入）
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    /// 把一个 `.` 分隔的部分拆成标识符数组。
    static func splitIdentifiers(_ part: String) -> [VersionIdentifier] {
        part.split(separator: ".", omittingEmptySubsequences: false).map { VersionIdentifier(String($0)) }
    }

    /// 解析版本号：`[v]core[-pre][+build]`。
    ///
    /// - Parameter value: 任意字符串（`nil` / 空串都会被当成「空版本」= 全 0）。
    /// - Returns: 核心段 + 可选预发布段；`+build` 已被截掉。
    public static func parse(_ value: String?) -> ParsedVersion {
        let normalized = normalize(value)
        // 先截 build metadata（它在 `+` 之后，可能出现在 pre 之后）
        let withoutBuild: String
        if let plus = normalized.firstIndex(of: "+") {
            withoutBuild = String(normalized[normalized.startIndex..<plus])
        } else {
            withoutBuild = normalized
        }
        if let dash = withoutBuild.firstIndex(of: "-") {
            return ParsedVersion(
                core: splitIdentifiers(String(withoutBuild[withoutBuild.startIndex..<dash])),
                pre: splitIdentifiers(String(withoutBuild[withoutBuild.index(after: dash)...]))
            )
        }
        return ParsedVersion(core: splitIdentifiers(withoutBuild))
    }

    /// 比较两个标识符：都是数字比数值；都是字符串按码位比（`beta` < `rc`）；混合时数字更大。
    static func compareIdentifier(_ a: VersionIdentifier, _ b: VersionIdentifier) -> Int {
        switch (a, b) {
        case (.number(let x), .number(let y)):
            return x == y ? 0 : (x > y ? 1 : -1)
        case (.text(let x), .text(let y)):
            if x == y { return 0 }
            // 用 `<` 而不是 `compare(_:)`：Swift 的 String `<` 是 Unicode 标量序，与 JS 的 UTF-16 码位序
            // 在纯 ASCII 上完全一致，版本标识符只可能是 ASCII 字母数字。
            return x < y ? -1 : 1
        case (.number, .text):
            return 1
        case (.text, .number):
            return -1
        }
    }

    /// 比较两个版本号：`a > b` → 1，`a < b` → -1，相等 → 0。
    /// 三级比较：核心段（缺段补 0）→ 预发布段（无预发布的那方更大）→ 预发布标识符逐个比。
    /// `nil` / 空串按全 0 处理，不抛错。
    public static func compare(_ a: String?, _ b: String?) -> Int {
        let left = parse(a)
        let right = parse(b)

        let length = max(left.core.count, right.core.count)
        for index in 0..<length {
            // 缺段补 0：这是「位数不等」那条语义的落点
            let leftPart = index < left.core.count ? left.core[index] : .number(0)
            let rightPart = index < right.core.count ? right.core[index] : .number(0)
            let compared = compareIdentifier(leftPart, rightPart)
            if compared != 0 { return compared }
        }

        // 核心段相等 → 正式版（无 pre）大于预发布版
        switch (left.pre, right.pre) {
        case (nil, nil): return 0
        case (nil, _): return 1
        case (_, nil): return -1
        case (let l?, let r?):
            let preLength = max(l.count, r.count)
            for index in 0..<preLength {
                // 段数不同：前缀全部相等时，段数少的更小（semver §11.4.4）
                guard index < l.count else { return -1 }
                guard index < r.count else { return 1 }
                let compared = compareIdentifier(l[index], r[index])
                if compared != 0 { return compared }
            }
            return 0
        }
    }

}

// MARK: - 顶层便捷函数

/// 比较两个版本号。这是唯一的排序入口：`NwjsVersion` 与 `NwjsVersionAdvisor` 都走它。
public func compareVersions(_ a: String, _ b: String) -> Int {
    Semver.compare(a, b)
}
