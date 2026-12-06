import SwiftUI
import TsumigeyaCore

struct LiveAssistanceView: View {
    var session: AssistanceSession

    private enum WorkspaceTab: String, Identifiable {
        case quick
        case scanner
        case browse

        var id: String { rawValue }
    }

    private enum ScanType: String, CaseIterable, Identifiable {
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

        static var firstScanOptions: [ScanType] {
            [.exact, .biggerThan, .smallerThan, .between, .unknown]
        }

        static var nextScanOptions: [ScanType] {
            [.exact, .increased, .increasedBy, .decreased, .decreasedBy, .changed, .unchanged, .biggerThan, .smallerThan, .between]
        }
    }

    private struct ScanSnapshot {
        let candidates: Set<String>
        let previousValues: [String: Double]
        let step: Int
    }

    private enum BrowseFilter: String, Identifiable {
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

    @State private var activeTab: WorkspaceTab = .quick
    @State private var hasInitializedTab = false

    // CE 扫描状态
    @State private var scanType: ScanType = .exact
    @State private var scanValue = ""
    @State private var scanMaxValue = ""
    @State private var scanHistory: [ScanSnapshot] = []
    @State private var scanFilterQuery = ""
    @State private var pinnedKeys: [String] = []

    // 数据浏览与行内编辑状态
    @State private var browseQuery = ""
    @State private var browseFilter: BrowseFilter = .all
    @State private var editingKey: String?
    @State private var draft = ""
    @State private var confirmReset = false

    private var isRGSS: Bool { session.project?.engine == .rgss }
    private var isReady: Bool { session.liveState?.ready == true }
    private var isBusy: Bool { session.pendingCommand != nil || !isReady }
    private var allVariables: [AssistanceVariable] { session.liveState?.variables ?? [] }
    private var quickState: [String: JSONValue] { session.liveState?.quickState ?? [:] }
    private var lockedCount: Int { allVariables.filter(\.locked).count }
    private var currentScan: ScanSnapshot? { scanHistory.last }
    private var isScanning: Bool { currentScan != nil }

    private var availableTabs: [WorkspaceTab] {
        isRGSS ? [.quick, .scanner, .browse] : [.scanner, .browse]
    }

    private var browseFilters: [BrowseFilter] {
        if isRGSS {
            return [.all, .actor, .item, .weapon, .armor, .variable, .toggle, .locked]
        }
        return [.all, .number, .toggle, .text, .locked]
    }

    private var watchRows: [AssistanceVariable] {
        let byKey = Dictionary(uniqueKeysWithValues: allVariables.map { ($0.key, $0) })
        var ordered: [AssistanceVariable] = []
        var seen = Set<String>()
        for key in pinnedKeys {
            if let row = byKey[key], seen.insert(key).inserted { ordered.append(row) }
        }
        for row in allVariables where row.locked {
            if seen.insert(row.key).inserted { ordered.append(row) }
        }
        return ordered
    }

    private var scanResultRows: [AssistanceVariable] {
        guard let currentScan else { return [] }
        return allVariables.filter { row in
            guard currentScan.candidates.contains(row.key) else { return false }
            if scanFilterQuery.isEmpty { return true }
            return row.name.localizedCaseInsensitiveContains(scanFilterQuery)
                || row.key.localizedCaseInsensitiveContains(scanFilterQuery)
                || display(row.value).localizedCaseInsensitiveContains(scanFilterQuery)
        }
    }

    private var browseRows: [AssistanceVariable] {
        allVariables.filter { row in
            switch browseFilter {
            case .all: break
            case .actor: guard row.key.hasPrefix("actor:") || row.key == "gold" else { return false }
            case .item: guard row.key.hasPrefix("item:0:") else { return false }
            case .weapon: guard row.key.hasPrefix("item:1:") else { return false }
            case .armor: guard row.key.hasPrefix("item:2:") else { return false }
            case .variable: guard row.key.hasPrefix("variables:") else { return false }
            case .toggle:
                if isRGSS { guard row.key.hasPrefix("switches:") else { return false } }
                else { guard case .bool = row.value else { return false } }
            case .number: guard number(row.value) != nil else { return false }
            case .text: guard case .string = row.value else { return false }
            case .locked: guard row.locked else { return false }
            }
            if browseQuery.isEmpty { return true }
            return row.name.localizedCaseInsensitiveContains(browseQuery)
                || row.key.localizedCaseInsensitiveContains(browseQuery)
                || display(row.value).localizedCaseInsensitiveContains(browseQuery)
        }
    }

    private var canRunScan: Bool {
        guard isReady else { return false }
        if scanType.needsSingleValue { return Double(scanValue) != nil }
        if scanType.needsRange { return Double(scanValue) != nil && Double(scanMaxValue) != nil }
        return true
    }

    private func display(_ value: JSONValue) -> String {
        switch value {
        case .bool(let b): return b ? L("开启") : L("关闭")
        case .int(let n): return "\(n)"
        case .double(let n): return n.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(n))" : String(format: "%.2f", n)
        case .string(let s): return s
        default:
            return (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }
    }

    private func formatNumber(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(value))" : String(format: "%.2f", value)
    }

    private func number(_ value: JSONValue) -> Double? {
        switch value {
        case .int(let n): return Double(n)
        case .double(let n): return n
        default: return nil
        }
    }

    private func currentNumericMap() -> [String: Double] {
        Dictionary(uniqueKeysWithValues: allVariables.compactMap { row in number(row.value).map { (row.key, $0) } })
    }

    private func performScan(_ forcedType: ScanType? = nil) {
        let mode = forcedType ?? scanType
        let current = currentNumericMap()
        let v1 = Double(scanValue)
        let v2 = Double(scanMaxValue)

        if let prev = currentScan {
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
            scanHistory.append(ScanSnapshot(candidates: nextCandidates, previousValues: current, step: prev.step + 1))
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
            scanHistory = [ScanSnapshot(candidates: Set(matched), previousValues: current, step: 1)]
            if scanType == .unknown { scanType = .changed }
        }
    }

    private func resetScan() {
        scanHistory = []
        scanFilterQuery = ""
        if !ScanType.firstScanOptions.contains(scanType) {
            scanType = .exact
        }
    }

    private func undoScan() {
        guard !scanHistory.isEmpty else { return }
        scanHistory.removeLast()
        if scanHistory.isEmpty {
            if !ScanType.firstScanOptions.contains(scanType) { scanType = .exact }
        }
    }

    private func toggleWatch(_ key: String) {
        if let idx = pinnedKeys.firstIndex(of: key) {
            pinnedKeys.remove(at: idx)
        } else {
            pinnedKeys.append(key)
        }
    }

    private func sendExec(_ key: String, value: String = "null") {
        session.sendLive(action: "exec", key: key, value: value)
    }

    private func encodedValue(for row: AssistanceVariable, raw: String) -> String? {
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

    private func encodedCurrent(_ value: JSONValue) -> String? {
        (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) }
    }

    private func commitEdit(_ row: AssistanceVariable, lock: Bool) {
        guard let encoded = encodedValue(for: row, raw: draft) else { return }
        session.sendLive(action: lock ? "lock" : "set", key: row.key, value: encoded)
        editingKey = nil
    }

    private func nudge(_ row: AssistanceVariable, delta: Int) {
        guard let current = number(row.value) else { return }
        let next = current + Double(delta)
        let isInt: Bool = { if case .int = row.value { return true }; return false }()
        let raw = isInt ? "\(Int(next))" : "\(next)"
        draft = raw
        if let encoded = encodedValue(for: row, raw: raw) {
            session.sendLive(action: row.locked ? "lock" : "set", key: row.key, value: encoded)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            connectionBar

            if session.installed && session.options.cheats {
                workspaceTabBar

                switch activeTab {
                case .quick where isRGSS:
                    rgssQuickPanel
                case .scanner:
                    scannerWorkspace
                default:
                    browseWorkspace
                }
            }
        }
        .onAppear {
            if !hasInitializedTab {
                activeTab = isRGSS ? .quick : .scanner
                hasInitializedTab = true
            }
        }
        .task(id: session.project?.identity) {
            var previous: String?
            while !Task.isCancelled {
                session.refreshLive()
                if previous != session.liveState?.session {
                    resetScan()
                    editingKey = nil
                    previous = session.liveState?.session
                }
                do { try await Task.sleep(for: .milliseconds(700)) } catch { break }
            }
        }
        .confirmationDialog(L("解除本次全部锁定？"), isPresented: $confirmReset) {
            Button(L("解除全部锁定"), role: .destructive) {
                session.sendLive(action: "reset", key: "", value: "null")
            }
        }
    }

    // MARK: - 顶部连接状态与分栏

    private var connectionBar: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(isReady ? Color.green : Color.tsumigeyaCaution)
                .frame(width: 8, height: 8)
            Text(session.liveMessage)
                .font(.callout)
                .foregroundStyle(isReady ? .primary : .secondary)
                .lineLimit(2)
                .textSelection(.enabled)

            Spacer(minLength: 8)

            if lockedCount > 0 {
                Button {
                    activeTab = .browse
                    browseFilter = .locked
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 10))
                        Text(String(format: L("已锁定 %lld"), lockedCount))
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Button {
                session.refreshLive()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help(L("刷新状态"))

            Button(L("全部重置")) {
                confirmReset = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isBusy)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private var workspaceTabBar: some View {
        HStack(spacing: 6) {
            ForEach(availableTabs) { tab in
                let selected = activeTab == tab
                Button {
                    activeTab = tab
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tabIcon(tab))
                            .font(.system(size: 11.5))
                        Text(tabTitle(tab))
                            .font(.callout.weight(selected ? .semibold : .regular))
                    }
                    .foregroundStyle(selected ? Color.tsumigeyaPrimaryLabel : .secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(selected ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(selected ? Color.clear : Color.tsumigeyaBorder))
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
    }

    private func tabIcon(_ tab: WorkspaceTab) -> String {
        switch tab {
        case .quick: return "bolt.fill"
        case .scanner: return "magnifyingglass"
        case .browse: return "list.bullet.rectangle"
        }
    }

    private func tabTitle(_ tab: WorkspaceTab) -> String {
        switch tab {
        case .quick: return L("快捷修改")
        case .scanner: return L("数值扫描")
        case .browse: return L("全部数据")
        }
    }

    // MARK: - RGSS 快捷控制面板

    private var rgssQuickPanel: some View {
        let clipOn = quickState["clip"]?.boolValue ?? false
        let encounterOff = quickState["encounter"]?.boolValue ?? false
        let speed = quickState["speed"]?.intValue ?? 1
        let moveSpeed = quickState["moveSpeed"]?.intValue ?? 4
        let inBattle = quickState["inBattle"]?.boolValue ?? false
        let goldVal = quickState["gold"]?.intValue

        return VStack(alignment: .leading, spacing: 12) {
            // 金钱与战斗
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(L("金钱与队伍"), systemImage: "bag.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if let goldVal {
                        Text("\(goldVal) G")
                            .font(.system(size: 15, weight: .bold, design: .monospaced))
                    }
                }

                HStack(spacing: 8) {
                    Button("+10,000 G") { sendExec("goldAdd", value: "10000") }
                        .buttonStyle(.bordered)
                    Button("+100,000 G") { sendExec("goldAdd", value: "100000") }
                        .buttonStyle(.bordered)
                    Button {
                        sendExec("recover")
                    } label: {
                        Label(L("全队满血满蓝"), systemImage: "heart.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    Spacer()
                }
                .controlSize(.small)

                HStack(spacing: 8) {
                    Button(L("战斗胜利")) { sendExec("battleWin") }
                        .buttonStyle(.bordered)
                        .disabled(!inBattle)
                    Button(L("退出战斗")) { sendExec("battleEscape") }
                        .buttonStyle(.bordered)
                        .disabled(!inBattle)
                    if !inBattle {
                        Text(L("进入战斗后可用"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .controlSize(.small)
            }
            .padding(14)
            .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
            .disabled(isBusy)

            // 探索与倍速
            VStack(alignment: .leading, spacing: 10) {
                Label(L("探索与倍速"), systemImage: "hare.fill")
                    .font(.system(size: 13, weight: .semibold))

                HStack(spacing: 12) {
                    Toggle(L("穿墙移动"), isOn: Binding(
                        get: { clipOn },
                        set: { sendExec("clip", value: $0 ? "true" : "false") }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)

                    Toggle(L("禁止随机遇敌"), isOn: Binding(
                        get: { encounterOff },
                        set: { sendExec("encounter", value: $0 ? "true" : "false") }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    Spacer()
                }

                HStack(spacing: 8) {
                    Text(L("游戏倍速"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .leading)
                    ForEach(1...5, id: \.self) { rate in
                        segmentButton("\(rate)×", active: speed == rate) {
                            sendExec("speed", value: "\(rate)")
                        }
                    }
                    Spacer()
                }

                HStack(spacing: 8) {
                    Text(L("移动速度"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .leading)
                    ForEach(1...6, id: \.self) { ms in
                        segmentButton("\(ms)", active: moveSpeed == ms) {
                            sendExec("moveSpeed", value: "\(ms)")
                        }
                    }
                    Spacer()
                }
            }
            .padding(14)
            .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
            .disabled(isBusy)

            // 背包批量填充
            VStack(alignment: .leading, spacing: 10) {
                Label(L("物品背包快捷填充"), systemImage: "shippingbox.fill")
                    .font(.system(size: 13, weight: .semibold))
                HStack(spacing: 8) {
                    Button(L("全部道具 ×99")) { sendExec("itemAll", value: "{\"kind\":0,\"count\":99}") }
                    Button(L("全部武器 ×99")) { sendExec("itemAll", value: "{\"kind\":1,\"count\":99}") }
                    Button(L("全部防具 ×99")) { sendExec("itemAll", value: "{\"kind\":2,\"count\":99}") }
                    Spacer()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(14)
            .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
            .disabled(isBusy)

            if !watchRows.isEmpty {
                watchlistCard
            }
        }
    }

    private func segmentButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.monospacedDigit().weight(active ? .semibold : .regular))
                .foregroundStyle(active ? Color.tsumigeyaPrimaryLabel : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(active ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(active ? Color.clear : Color.tsumigeyaBorder))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Cheat Engine 风格数值扫描器

    private var scannerWorkspace: some View {
        VStack(alignment: .leading, spacing: 12) {
            // CE 控制面板
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(L("数值扫描器"), systemImage: "magnifyingglass")
                        .font(.system(size: 13, weight: .semibold))
                    if let currentScan {
                        Text(String(format: L("第 %lld 次扫描 · 找到 %lld 项"), currentScan.step, scanResultRows.count))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.green)
                    }
                    Spacer()
                    if !scanHistory.isEmpty {
                        Button(L("撤销上一步")) { undoScan() }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        Button(L("新的扫描")) { resetScan() }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                }

                HStack(spacing: 8) {
                    Picker(L("扫描类型"), selection: $scanType) {
                        ForEach(isScanning ? ScanType.nextScanOptions : ScanType.firstScanOptions) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 132)

                    if scanType.needsSingleValue {
                        TextField(L("输入目标数值"), text: $scanValue)
                            .formFieldStyle()
                            .frame(maxWidth: 140)
                            .onSubmit { if canRunScan { performScan() } }
                    } else if scanType.needsRange {
                        TextField(L("最小值"), text: $scanValue)
                            .formFieldStyle()
                            .frame(maxWidth: 96)
                        Text("–").foregroundStyle(.secondary)
                        TextField(L("最大值"), text: $scanMaxValue)
                            .formFieldStyle()
                            .frame(maxWidth: 96)
                            .onSubmit { if canRunScan { performScan() } }
                    }

                    Button(isScanning ? L("再次扫描") : L("首次扫描")) {
                        performScan()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!canRunScan)

                    Spacer()
                }
                .disabled(!isReady)

                if isScanning {
                    HStack(spacing: 6) {
                        Text(L("快捷复扫"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button(L("增加了")) { scanType = .increased; performScan(.increased) }
                        Button(L("减少了")) { scanType = .decreased; performScan(.decreased) }
                        Button(L("数值变化")) { scanType = .changed; performScan(.changed) }
                        Button(L("数值未变")) { scanType = .unchanged; performScan(.unchanged) }
                        Spacer()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!isReady)
                } else {
                    Text(L("先输入已知数值点「首次扫描」（或选「未知初始值」），再到游戏里改变该数值后点「再次扫描」逐次缩小范围。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))

            // 扫描结果列表（含上次值对比与实时变红高亮）
            if let currentScan {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(L("扫描结果"))
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        TextField(L("在结果中筛选名称…"), text: $scanFilterQuery)
                            .formFieldStyle()
                            .frame(maxWidth: 200)
                    }

                    if scanResultRows.isEmpty {
                        Text(L("当前没有符合条件的条目，可点「撤销上一步」或「新的扫描」。"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 18)
                    } else {
                        HStack {
                            Text(L("名称 / 键")).frame(maxWidth: .infinity, alignment: .leading)
                            Text(L("上次值")).frame(width: 72, alignment: .trailing)
                            Text(L("当前值")).frame(width: 92, alignment: .trailing)
                            Text(L("操作")).frame(width: 72, alignment: .trailing)
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)

                        LazyVStack(spacing: 5) {
                            ForEach(Array(scanResultRows.prefix(100))) { row in
                                scanResultRow(row, previous: currentScan.previousValues[row.key])
                            }
                        }

                        if scanResultRows.count > 100 {
                            Text(L("仅展示前 100 条结果，请继续再次扫描缩小范围。"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(14)
                .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
            }

            // 下方 CE 监控与锁定列表
            watchlistCard
        }
    }

    @ViewBuilder
    private func scanResultRow(_ row: AssistanceVariable, previous: Double?) -> some View {
        let nowNum = number(row.value)
        let changedNow = (nowNum != nil && previous != nil && nowNum != previous)
        let isEditing = editingKey == row.key
        let isWatched = pinnedKeys.contains(row.key)

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Button {
                    toggleWatch(row.key)
                } label: {
                    Image(systemName: isWatched ? "star.fill" : "star")
                        .font(.system(size: 11.5))
                        .foregroundStyle(isWatched ? .yellow : .secondary)
                }
                .buttonStyle(.plain)
                .help(isWatched ? L("移出监控列表") : L("加入下方监控列表"))

                VStack(alignment: .leading, spacing: 1) {
                    Text(row.name)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(row.locked ? .green : .primary)
                        .lineLimit(1)
                    Text(row.key)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(previous.map(formatNumber) ?? "—")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 72, alignment: .trailing)

                Button {
                    if isEditing {
                        editingKey = nil
                    } else {
                        editingKey = row.key
                        draft = row.value.stringValue ?? display(row.value)
                    }
                } label: {
                    Text(display(row.value))
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .foregroundStyle(changedNow ? .orange : .primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            changedNow ? Color.orange.opacity(0.14) : Color.tsumigeyaCard,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(changedNow ? Color.orange.opacity(0.4) : Color.tsumigeyaBorder)
                        )
                }
                .buttonStyle(.plain)
                .frame(width: 92, alignment: .trailing)

                HStack(spacing: 4) {
                    lockToggleButton(for: row)
                }
                .frame(width: 72, alignment: .trailing)
            }

            if isEditing {
                inlineEditor(for: row)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            row.locked ? Color.green.opacity(0.06) : Color.tsumigeyaSurface,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(row.locked ? Color.green.opacity(0.32) : Color.tsumigeyaBorder)
        )
        .disabled(isBusy)
    }

    private var watchlistCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(L("监控与锁定列表"), systemImage: "pin.fill")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if !pinnedKeys.isEmpty {
                    Button(L("清空收藏")) { pinnedKeys.removeAll() }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
            }

            if watchRows.isEmpty {
                Text(L("点击任意变量左侧的 ★ 即可固定到这里，随时微调或锁定，切换扫描条件也不会丢失。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                LazyVStack(spacing: 6) {
                    ForEach(watchRows) { row in
                        variableRow(row)
                    }
                }
            }
        }
        .padding(14)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    // MARK: - 全部数据分栏浏览

    private var browseWorkspace: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField(L("搜索变量、名称或数值"), text: $browseQuery)
                    .textFieldStyle(.plain)
                if !browseQuery.isEmpty {
                    Button { browseQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(browseFilters) { item in
                        let active = browseFilter == item
                        Button {
                            browseFilter = item
                        } label: {
                            Text(item.title)
                                .font(.caption.weight(active ? .semibold : .regular))
                                .foregroundStyle(active ? Color.tsumigeyaPrimaryLabel : .secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(active ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface, in: Capsule())
                                .overlay(Capsule().strokeBorder(active ? Color.clear : Color.tsumigeyaBorder))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack {
                Text(String(format: L("共 %lld 条"), browseRows.count))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
            }

            if browseRows.isEmpty {
                Text(isReady ? L("没有符合条件的变量。") : L("进入游戏并读取存档后，变量列表会自动显示在这里。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 24)
            } else {
                LazyVStack(spacing: 6) {
                    ForEach(Array(browseRows.prefix(100))) { row in
                        variableRow(row)
                    }
                }
                if browseRows.count > 100 {
                    Text(L("仅展示前 100 条结果，请输入关键词或使用数值搜索进一步缩小范围。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    // MARK: - 通用变量行与行内编辑器

    @ViewBuilder
    private func variableRow(_ row: AssistanceVariable) -> some View {
        let isEditing = editingKey == row.key
        let isWatched = pinnedKeys.contains(row.key)

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    toggleWatch(row.key)
                } label: {
                    Image(systemName: isWatched ? "star.fill" : "star")
                        .font(.system(size: 11.5))
                        .foregroundStyle(isWatched ? .yellow : .secondary)
                }
                .buttonStyle(.plain)
                .help(isWatched ? L("移出监控列表") : L("加入下方监控列表"))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(row.name)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(row.locked ? .green : .primary)
                            .lineLimit(1)
                        if row.locked {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.green)
                        }
                    }
                    Text(row.key)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .textSelection(.enabled)
                }

                Spacer(minLength: 8)

                if case .bool(let currentBool) = row.value {
                    Toggle("", isOn: Binding(
                        get: { currentBool },
                        set: { next in
                            session.sendLive(action: row.locked ? "lock" : "set", key: row.key, value: next ? "true" : "false")
                        }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.small)

                    lockToggleButton(for: row)
                } else {
                    Button {
                        if isEditing {
                            editingKey = nil
                        } else {
                            editingKey = row.key
                            draft = row.value.stringValue ?? display(row.value)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(display(row.value))
                                .font(.callout.monospacedDigit().weight(.semibold))
                                .lineLimit(1)
                            Image(systemName: isEditing ? "chevron.up" : "pencil")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
                    }
                    .buttonStyle(.plain)

                    lockToggleButton(for: row)
                }
            }

            if isEditing {
                inlineEditor(for: row)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            row.locked ? Color.green.opacity(0.06) : Color.tsumigeyaSurface,
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(row.locked ? Color.green.opacity(0.32) : Color.tsumigeyaBorder)
        )
        .disabled(isBusy)
    }

    @ViewBuilder
    private func inlineEditor(for row: AssistanceVariable) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                TextField(row.value.stringValue == nil ? L("输入目标数值") : L("输入目标文字"), text: $draft)
                    .formFieldStyle()
                    .onSubmit { commitEdit(row, lock: false) }
                Button(L("写入")) { commitEdit(row, lock: false) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(encodedValue(for: row, raw: draft) == nil)
                Button(L("写入并锁定")) { commitEdit(row, lock: true) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(encodedValue(for: row, raw: draft) == nil)
                Button(L("取消")) { editingKey = nil }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            if number(row.value) != nil {
                HStack(spacing: 5) {
                    ForEach([-100, -10, -1, 1, 10, 100], id: \.self) { delta in
                        Button(delta > 0 ? "+\(delta)" : "\(delta)") {
                            nudge(row, delta: delta)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    Spacer()
                }
            }
        }
        .padding(.top, 2)
    }

    private func lockToggleButton(for row: AssistanceVariable) -> some View {
        Button {
            if row.locked {
                session.sendLive(action: "unlock", key: row.key, value: "null")
            } else if let encoded = encodedCurrent(row.value) {
                session.sendLive(action: "lock", key: row.key, value: encoded)
            }
        } label: {
            Image(systemName: row.locked ? "lock.fill" : "lock.open")
                .font(.system(size: 11.5))
                .foregroundStyle(row.locked ? .green : .secondary)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help(row.locked ? L("解除锁定") : L("锁定当前值"))
    }
}
