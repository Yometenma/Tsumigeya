import Foundation
import TsumigeyaCore

enum LiveScanType: String, CaseIterable, Identifiable {
    case exact
    case biggerThan
    case smallerThan
    case between
    case unknown
    case increased
    case increasedBy
    case decreased
    case decreasedBy
    case changed
    case unchanged

    var id: String { rawValue }

    var title: String {
        switch self {
        case .exact: return L("精确数值")
        case .biggerThan: return L("大于")
        case .smallerThan: return L("小于")
        case .between: return L("介于区间")
        case .unknown: return L("未知初始值")
        case .increased: return L("增加了")
        case .increasedBy: return L("增加了指定值")
        case .decreased: return L("减少了")
        case .decreasedBy: return L("减少了指定值")
        case .changed: return L("数值变化")
        case .unchanged: return L("数值未变")
        }
    }

    var needsSingleValue: Bool {
        switch self {
        case .exact, .biggerThan, .smallerThan, .increasedBy, .decreasedBy: return true
        default: return false
        }
    }

    var needsRange: Bool { self == .between }

    static var firstScanOptions: [LiveScanType] {
        [.exact, .biggerThan, .smallerThan, .between, .unknown]
    }

    static var nextScanOptions: [LiveScanType] {
        [.exact, .increased, .increasedBy, .decreased, .decreasedBy, .changed, .unchanged, .biggerThan, .smallerThan, .between]
    }
}

struct LiveScanSnapshot {
    let candidates: Set<String>
    let previousValues: [String: Double]
    let step: Int
}

enum LiveBrowseFilter: String, Identifiable {
    case all, actor, item, weapon, armor, variable, toggle, number, text, locked

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return L("全部")
        case .actor: return L("角色")
        case .item: return L("道具")
        case .weapon: return L("武器")
        case .armor: return L("防具")
        case .variable: return L("变量")
        case .toggle: return L("开关")
        case .number: return L("数值")
        case .text: return L("文字")
        case .locked: return L("已锁定")
        }
    }
}

enum LiveAssistanceScanner {
    static func number(_ value: JSONValue) -> Double? {
        switch value {
        case .int(let n): return Double(n)
        case .double(let n): return n
        default: return nil
        }
    }

    static func display(_ value: JSONValue) -> String {
        switch value {
        case .bool(let b): return b ? L("开启") : L("关闭")
        case .int(let n): return "\(n)"
        case .double(let n): return n.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(n))" : String(format: "%.2f", n)
        case .string(let s): return s
        default:
            return (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
    }

    static func formatNumber(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(value))" : String(format: "%.2f", value)
    }

    static func numericMap(from variables: [AssistanceVariable]) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: variables.compactMap { row in number(row.value).map { (row.key, $0) } })
    }

    static func nextSnapshot(
        previous: LiveScanSnapshot?,
        variables: [AssistanceVariable],
        mode: LiveScanType,
        v1: Double?,
        v2: Double?
    ) -> LiveScanSnapshot {
        let current = numericMap(from: variables)
        if let prev = previous {
            let nextCandidates = prev.candidates.filter { key in
                guard let now = current[key], let old = prev.previousValues[key] else { return false }
                switch mode {
                case .exact: return v1.map { now == $0 } ?? false
                case .biggerThan: return v1.map { now > $0 } ?? false
                case .smallerThan: return v1.map { now < $0 } ?? false
                case .between:
                    guard let low = v1, let high = v2 else { return false }
                    return now >= min(low, high) && now <= max(low, high)
                case .unknown: return true
                case .increased: return now > old
                case .increasedBy: return v1.map { abs((now - old) - $0) < 1e-6 } ?? false
                case .decreased: return now < old
                case .decreasedBy: return v1.map { abs((old - now) - $0) < 1e-6 } ?? false
                case .changed: return now != old
                case .unchanged: return now == old
                }
            }
            return LiveScanSnapshot(candidates: nextCandidates, previousValues: current, step: prev.step + 1)
        } else {
            let matched = current.filter { _, now in
                switch mode {
                case .exact: return v1.map { now == $0 } ?? false
                case .biggerThan: return v1.map { now > $0 } ?? false
                case .smallerThan: return v1.map { now < $0 } ?? false
                case .between:
                    guard let low = v1, let high = v2 else { return false }
                    return now >= min(low, high) && now <= max(low, high)
                default: return true
                }
            }.keys
            return LiveScanSnapshot(candidates: Set(matched), previousValues: current, step: 1)
        }
    }

    static func encodedValue(for row: AssistanceVariable, raw: String) -> String? {
        let value: JSONValue
        switch row.value {
        case .string:
            value = .string(raw)
        case .int, .double:
            guard let parsed = Double(raw), parsed.isFinite, abs(parsed) <= 1e12 else { return nil }
            if case .int = row.value, let integer = Int(raw) {
                value = .int(integer)
            } else {
                value = .double(parsed)
            }
        default:
            return nil
        }
        return (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) }
    }
}
