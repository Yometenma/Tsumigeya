import SwiftUI
import TsumigeyaCore

/// iOS 端原生引擎（mkxp-z / RGSS）运行期实时修改器面板，通过 AssistanceBridge 读写 state.json / command.json。
struct IOSLiveTrainerSheet: View {
    let game: GameRecord
    @Environment(\.dismiss) private var dismiss

    @State private var project: AssistanceProject?
    @State private var snapshot: AssistanceSnapshot?
    @State private var searchText = ""
    @State private var editingValues: [String: String] = [:]
    @State private var errorMessage: String?
    @State private var statusMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                } else if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundStyle(.green)
                    }
                }

                if let snapshot, snapshot.ready {
                    Section {
                        TextField(L("搜索变量、金钱、角色或开关…"), text: $searchText)
                        Button(role: .destructive) {
                            sendCommand(action: "reset", key: "")
                        } label: {
                            Label(L("解除所有锁定"), systemImage: "lock.open")
                        }
                    }

                    let filtered = snapshot.variables.filter { v in
                        searchText.isEmpty
                            || v.name.localizedCaseInsensitiveContains(searchText)
                            || v.key.localizedCaseInsensitiveContains(searchText)
                    }
                    Section(L("实时变量（%lld 项）", Int64(filtered.count))) {
                        ForEach(filtered.prefix(120)) { variable in
                            variableRow(variable)
                        }
                    }
                } else {
                    Section {
                        Text(L("尚未连接到游戏运行时。请先在作品详情页「翻译与修改器」中开启修改器，并进入游戏存档画面后再刷新。"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(L("实时修改器"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                let folder = DetectPath.gameDirForFiles(game.gamePath)
                project = try? AssistanceProject.detect(folder: folder)
                refresh()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1.5))
                    refresh(silent: true)
                }
            }
        }
    }

    @ViewBuilder
    private func variableRow(_ variable: AssistanceVariable) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(variable.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer()
                if variable.locked {
                    Image(systemName: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }

            if case .bool(let current) = variable.value {
                HStack {
                    Toggle(current ? "ON" : "OFF", isOn: Binding(
                        get: { current },
                        set: { sendCommand(action: "set", key: variable.key, value: .bool($0)) }
                    ))
                    .labelsHidden()
                    Spacer()
                    Button(variable.locked ? L("解锁") : L("锁定")) {
                        sendCommand(action: variable.locked ? "unlock" : "lock", key: variable.key, value: .bool(current))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else {
                HStack(spacing: 8) {
                    TextField("", text: Binding(
                        get: { editingValues[variable.key] ?? displayString(variable.value) },
                        set: { editingValues[variable.key] = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.numbersAndPunctuation)

                    Button(L("修改")) {
                        if let parsed = parseValue(editingValues[variable.key] ?? displayString(variable.value), like: variable.value) {
                            sendCommand(action: "set", key: variable.key, value: parsed)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button(variable.locked ? L("解锁") : L("锁定")) {
                        let parsed = parseValue(editingValues[variable.key] ?? displayString(variable.value), like: variable.value) ?? variable.value
                        sendCommand(action: variable.locked ? "unlock" : "lock", key: variable.key, value: parsed)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func displayString(_ value: JSONValue) -> String {
        switch value {
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        case .string(let s): return s
        case .bool(let b): return b ? "true" : "false"
        default: return ""
        }
    }

    private func parseValue(_ text: String, like template: JSONValue) -> JSONValue? {
        switch template {
        case .int:
            return Int(text.trimmingCharacters(in: .whitespaces)).map { .int($0) }
        case .double:
            return Double(text.trimmingCharacters(in: .whitespaces)).map { .double($0) }
        case .bool:
            return .bool(text.lowercased() == "true" || text == "1")
        case .string:
            return .string(text)
        default:
            return nil
        }
    }

    private func refresh(silent: Bool = false) {
        guard let project else { return }
        do {
            let state = try AssistanceBridge.read(project)
            snapshot = state
            if !silent { errorMessage = nil }
        } catch {
            if !silent { errorMessage = error.localizedDescription }
        }
    }

    private func sendCommand(action: String, key: String, value: JSONValue = .null) {
        guard let project, let snapshot else { return }
        do {
            _ = try AssistanceBridge.send(project, snapshot: snapshot, action: action, key: key, value: value)
            errorMessage = nil
            statusMessage = L("已发送修改指令。")
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                refresh(silent: true)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
