import SwiftUI
import TsumigeyaCore

struct LiveAssistanceView: View {
    var session: AssistanceSession
    @State private var query = ""
    @State private var draft = ""
    @State private var chosen: AssistanceVariable?
    @State private var action = "set"
    @State private var confirm = false
    @State private var confirmReset = false
    @State private var booleanDraft = false
    @State private var baseline: [String: Double]?
    @State private var candidates: Set<String>?
    @State private var knownValue = ""
    private var variables: [AssistanceVariable] {
        (session.liveState?.variables ?? []).filter { row in
            (candidates == nil || candidates!.contains(row.key)) && (query.isEmpty || row.name.localizedCaseInsensitiveContains(query) || row.key.localizedCaseInsensitiveContains(query) || display(row.value).localizedCaseInsensitiveContains(query))
        }
    }
    private func display(_ value: JSONValue) -> String { (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "" }
    private func number(_ value: JSONValue) -> Double? {
        switch value { case .int(let n): Double(n); case .double(let n): n; default: nil }
    }
    private func scan(_ mode: String) {
        let rows = session.liveState?.variables ?? []
        let current = Dictionary(uniqueKeysWithValues: rows.compactMap { row in number(row.value).map { (row.key, $0) } })
        if mode == "unknown" || mode == "exact" {
            let target = Double(knownValue)
            candidates = Set(current.filter { mode == "unknown" || $0.value == target }.keys)
        } else if let baseline {
            candidates = Set((candidates ?? Set(baseline.keys)).filter { key in
                guard let old = baseline[key], let now = current[key] else { return false }
                switch mode { case "increased": return now > old; case "decreased": return now < old; case "changed": return now != old; default: return now == old }
            })
        }
        baseline = current
    }
    private func commandValue(_ row: AssistanceVariable) -> String? {
        let value: JSONValue
        switch row.value {
        case .bool: value = .bool(booleanDraft)
        case .string: value = .string(draft)
        case .int, .double:
            guard let number = Double(draft), number.isFinite, abs(number) <= 1e12 else { return nil }
            if case .int = row.value, let integer = Int(draft) { value = .int(integer) }
            else { value = .double(number) }
        default: return nil
        }
        return (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 连接状态条
            HStack(spacing: 10) {
                Circle()
                    .fill(session.liveState?.ready == true ? Color.green : Color.tsumigeyaCaution)
                    .frame(width: 7, height: 7)
                Text(session.liveMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Spacer()
                Button(L("刷新状态")) { session.refreshLive() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button(L("解除全部锁定")) { chosen = nil; action = "reset"; confirmReset = true }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(session.liveState?.ready != true || session.pendingCommand != nil)
            }
            .padding(12)
            .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))

            if session.installed && session.options.cheats {
                // CE 风格数值搜索器卡片
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("数值搜索器"))
                        .font(.system(size: 13.5, weight: .semibold))
                    HStack(spacing: 8) {
                        TextField(L("已知数值"), text: $knownValue)
                            .formFieldStyle()
                            .frame(maxWidth: 140)
                        Button(L("已知数值查找")) { scan("exact") }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(Double(knownValue) == nil)
                        Button(L("未知数值查找")) { scan("unknown") }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    .disabled(session.liveState?.ready != true)

                    HStack(spacing: 6) {
                        Button(L("增加")) { scan("increased") }
                        Button(L("减少")) { scan("decreased") }
                        Button(L("变化")) { scan("changed") }
                        Button(L("未变化")) { scan("unchanged") }
                        Spacer()
                        Button(L("显示全部")) { baseline = nil; candidates = nil }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(baseline == nil)
                }
                .padding(14)
                .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))

                // 实时变量列表
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        TextField(L("搜索变量、名称或数值"), text: $query)
                            .formFieldStyle()
                    }
                    Text(String(format: L("匹配 %@ 条，显示前 100 条；筛选依据每次查找时的数值快照。"), "\(variables.count)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    LazyVStack(spacing: 6) {
                        ForEach(Array(variables.prefix(100))) { row in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.name)
                                        .font(.callout.weight(.medium))
                                    Text(String(format: L("%@ = %@%@"), "\(row.key)", "\(display(row.value))", "\(row.locked ? L("（锁定中）") : "")"))
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                                Spacer()
                                Button(L("编辑")) {
                                    chosen = row
                                    draft = row.value.stringValue ?? display(row.value)
                                    booleanDraft = row.value.boolValue ?? false
                                    action = "set"
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                if row.locked {
                                    Button(L("解除锁定")) { session.sendLive(action: "unlock", key: row.key, value: "null") }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
                            .disabled(session.pendingCommand != nil || session.liveState?.ready != true)
                        }
                    }
                }
                .padding(14)
                .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
            }
        }
        .task(id: session.project?.identity) {
            var previous: String?
            while !Task.isCancelled {
                session.refreshLive()
                if previous != session.liveState?.session { baseline = nil; candidates = nil; chosen = nil; previous = session.liveState?.session }
                do { try await Task.sleep(for: .seconds(1)) } catch { break }
            }
        }
        .sheet(item: $chosen) { row in
            VStack(alignment: .leading, spacing: 16) {
                Text(L("修改游戏状态")).font(.title2.bold())
                Text("\(row.name)（\(row.key)）").textSelection(.enabled)
                Text(String(format: L("原值：%@"), "\(display(row.value))")).textSelection(.enabled)
                if case .bool = row.value {
                    Toggle(String(format: L("目标状态：%@"), "\(booleanDraft ? "开启" : "关闭")"), isOn: $booleanDraft)
                } else {
                    TextField(row.value.stringValue == nil ? L("输入目标数值") : L("输入目标文字"), text: $draft)
                }
                Text(L("只修改当前项目，不改变数值、开关或文字的类型。修改可能影响剧情或写入存档，请先备份。")).font(.caption)
                HStack {
                    Button(L("取消")) { chosen = nil }; Spacer()
                    Button(L("修改并锁定")) { action = "lock"; confirm = true }.disabled(commandValue(row) == nil)
                    Button(L("修改")) { action = "set"; confirm = true }.disabled(commandValue(row) == nil)
                }
            }.padding(24).frame(width: 520)
            .confirmationDialog(L("确认修改当前游戏状态？"), isPresented: $confirm) {
                Button(L("确认修改"), role: .destructive) { if let value = commandValue(row) { session.sendLive(action: action, key: row.key, value: value); chosen = nil } }
            } message: { Text(L("仅发送当前变量的新值。此操作可能改变游戏进度，移除辅助不能撤销已写入存档的修改。")) }
        }
        .confirmationDialog(L("解除本次全部锁定？"), isPresented: $confirmReset) {
            Button(L("解除全部锁定")) { session.sendLive(action: "reset", key: "", value: "null") }
        }
    }
}
