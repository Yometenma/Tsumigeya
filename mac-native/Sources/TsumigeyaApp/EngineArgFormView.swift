// 引擎参数表单：读引擎 manifest 的 schema，把 gameArgs 渲染成可编辑控件。
//
// 拆分自 `GameEditView.swift`（纯搬运，行为不变）：参数行与编辑页的保存逻辑无关，
// 分开后控件判据可以单独测（见 `EngineArgRowTests`）。
import SwiftUI
import AppKit
import TsumigeyaCore

/// 编辑页「引擎参数」区块（含标题行）。
struct EngineArgFormSection: View {
    let game: GameRecord
    /// 草稿里当前选中的引擎 folder（翻译参数名、取 schema 都用它）。
    let engine: String
    @Binding var gameArgs: [String: JSONValue]
    @Binding var saveError: String?
    @Binding var isOpen: Bool
    @Environment(AppStore.self) private var store: AppStore

    var body: some View {
        Section {
            // ⚠️ 按 `argsOpen` 显隐（同 `localSection` 的注释：只改图标不改内容 = 假折叠）
            if isOpen {
            if engine == "wine" {
                Button(L("选择 Windows 启动文件…")) {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = false
                    panel.canChooseFiles = true
                    panel.allowsMultipleSelection = false
                    panel.directoryURL = URL(fileURLWithPath: DetectPath.gameDirForFiles(game.gamePath))
                    panel.begin { response in
                        guard response == .OK, let url = panel.url else { return }
                        guard WineRuntime.isExecutable(url.path) else {
                            saveError = L("请选择有效的 Windows EXE。")
                            return
                        }
                        gameArgs["executable"] = .string(url.path)
                    }
                }
                .disabled(store.runningGames[game.id] != nil)
                Text(L("Wine 为每个游戏保留独立的 Windows 环境。依赖 Windows 专用驱动或反作弊的程序可能无法运行。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let manifest = store.manifest(for: engine),
               !manifest.gameArgs.isEmpty {
                ForEach(manifest.orderedGameArgs, id: \.name) { pair in
                    EngineArgRow(
                        name: pair.name,
                        def: pair.def,
                        engine: engine,
                        value: Binding(
                            get: { EngineArgs.value(for: pair.name, in: gameArgs, schema: pair.def) },
                            set: { newValue in
                                if let v = newValue {
                                    gameArgs[pair.name] = v
                                } else {
                                    gameArgs.removeValue(forKey: pair.name)
                                }
                            }),
                        availableVersions: store.availableVersions(for: pair.def, engine: engine)
                    )
                }
            } else if store.manifest(for: engine) == nil {
                // ⚠️ **引擎没装时要明确说**，不是显示空白。
                //    用户会以为「这个引擎没有参数」，而实际是「还没装所以读不到 schema」。
                Label(L("这个引擎还没装，读不到参数定义。去「引擎」页装好后再回来。"),
                      systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(L("这个引擎没有可调参数。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            }
        } header: {
            editSectionHeader(L("引擎参数"), L("与启动方式相关的设置"), isOpen: $isOpen)
        }
    }
}

// MARK: - 一个引擎参数行

struct EngineArgRow: View {
    let name: String
    let def: GameArgDef
    /// 引擎 folder（翻译参数名要用）。
    let engine: String
    @Binding var value: JSONValue?
    let availableVersions: [String]

    // 控件和测试共享同一套绑定，避免显示值与父层草稿脱节。
    var control: EngineArgs.Control {
        EngineArgs.control(
            for: def, engine: engine, key: name,
            availableVersions: availableVersions)
    }

    var booleanBinding: Binding<Bool> {
        Binding(
            get: { booleanCurrentValue },
            set: { value = .bool($0) }
        )
    }

    /// 数组参数的文本绑定（**一行一项**）。
    ///
    /// ⚠️ 一行一项而不是逗号分隔：`arguments` 里可能有空格
    ///    （`C:\Program Files\...`），逗号分隔会逼用户自己加引号。
    ///    空行与首尾空白丢弃；全空写回 `nil`（= 「不额外添加」，
    ///    而不是一个空数组占位）。
    ///
    /// ⚠️ 直接读 `value.arrayValue`：**不要**走
    ///    `EngineArgs.arrayValue(for:in:)` —— 那个函数要一个完整字典，
    ///    而这里只有当前参数的 Binding。曾经为了复用去包
    ///    `["x": value]`，键名对不上，读回永远是空。
    ///
    /// ⚠️ 控件与测试共用这一处，避免解析规则分叉。
    var arrayTextBinding: Binding<String> {
        Binding(
            get: {
                (value?.arrayValue ?? []).compactMap(\.stringValue).joined(separator: "\n")
            },
            set: { text in
                let items = text
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                value = items.isEmpty ? nil : .array(items.map { .string($0) })
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch control {
            case .boolean:
                Toggle(label, isOn: booleanBinding)

            case .text:
                HStack(spacing: 10) {
                    labelText
                    TextField("", text: Binding(
                        get: { value?.stringValue ?? "" },
                        set: { value = $0.isEmpty ? nil : .string($0) }
                    ))
                    .textFieldStyle(.roundedBorder)
                }

            case .integer:
                HStack(spacing: 10) {
                    labelText
                    TextField("", value: Binding(
                        get: { value?.intValue ?? 0 },
                        set: { value = .int($0) }
                    ), format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 120)
                }

            case .float:
                HStack(spacing: 10) {
                    labelText
                    TextField("", value: Binding(
                        get: { value?.doubleValue ?? 0 },
                        set: { value = .double($0) }
                    ), format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 120)
                }

            case .dropdown(let options):
                HStack(spacing: 10) {
                    labelText
                    if let rich = EngineArgsOptions.options(engine: engine, key: name) {
                        Picker("", selection: Binding(
                            // ⚠️ **必须用 normalizedValue 同时认 string 与 int**。
                            //    真机数据里 `rgssVersion` 存的是**数字 0**（不是 "0"），
                            //    而 JSONValue.int(0).stringValue 是 nil
                            //    → Picker 匹配不上任何 tag → 显示裸数字（用户截了图报过来）。
                            get: { EngineArgsOptions.normalizedValue(value)
                                    ?? rich.first?.value ?? "" },
                            // ⚠️ **写回时必须写 int**：mkxp-row 的
                            //    `MkxpzConfig.build` 用 `.int(rgssVersion)`，
                            //    而 `resolveRtp` 同时认 int 与 string。
                            //    但保持与 manifest 一致的 int 更安全（少一次转换）。
                            set: { value = Int($0).map { JSONValue.int($0) } ?? .string($0) }
                        )) {
                            ForEach(rich, id: \.value) { opt in
                                Text(opt.label).tag(opt.value)
                            }
                            if let v = EngineArgsOptions.normalizedValue(value),
                               !EngineArgsOptions.isKnown(v, options: rich) {
                                Text(String(format: L("未知值（%@）"), "\(v)")).tag(v)
                            }
                        }
                        .labelsHidden()
                    } else {
                        Picker("", selection: Binding(
                            get: { value?.stringValue ?? options.first ?? "" },
                            set: { value = .string($0) }
                        )) {
                            ForEach(options, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                    }
                }

            case .multiVersion(let versions):
                HStack(spacing: 10) {
                    labelText
                    if versions.isEmpty {
                        // ⚠️ **没有可选版本时明确说**，不是画一个空下拉
                        Text(L("磁盘上还没有可选版本"))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        Picker("", selection: Binding(
                            get: { value?.stringValue ?? versions.last ?? "" },
                            set: { value = .string($0) }
                        )) {
                            ForEach(versions, id: \.self) { Text($0).tag($0) }
                        }
                        .labelsHidden()
                    }
                }

            case .array:
                // ⚠️ **必须可编辑**：`RTP`（mkxp-z 的额外归档目录）与
                //    `arguments`（Wine 的启动参数）都会被启动流程真的读走
                //    （`MkxpzConfig.resolveRtp` / `WineRuntime.plan`）。
                //    只画成一行只读文本，等于这两个参数永远改不了。
                VStack(alignment: .leading, spacing: 3) {
                    labelText
                    TextField("", text: arrayTextBinding, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...6)
                        .font(.system(size: 11, design: .monospaced))
                    Text(L("一行一项；留空表示不额外添加。"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

            case .unsupported(let type):
                // ⚠️ **不静默跳过**（跳过会让用户以为参数不存在）
                HStack(spacing: 8) {
                    labelText
                    Text(String(format: L("不支持的类型「%@」（只读）"), "\(type ?? "?")"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    /// 布尔参数的**当前值**。
    ///
    /// ⚠️ 直接读 `value`（binding）再回落 schema 的 default —— **判据与
    ///    `EngineArgs.booleanValue(for:in:schema:)` 完全一致**，只是不经过
    ///    「按 key 从字典取」那一步（这里只有当前参数的 Binding，没有整个字典；
    ///    伪造一个字典会因键名对不上而永远取不到值，见 `arrayTextBinding` 的注释）。
    ///    改动任何一边都要同步另一边。
    private var booleanCurrentValue: Bool {
        if let v = value?.boolValue { return v }
        if let d = def.defaultValue?.boolValue { return d }
        return false
    }

    private var label: String {
        // ⚠️ **必须走翻译层**，不能直接用 `def.label`（那是英文，
        //    快照实测看到 `Start in Fullscreen` / `RGSS Version`）。
        //
        //    退化顺序：我们的中文表 → manifest 的英文 label → 键名。
        //    判据在 `EngineArgsLabels.label(...)`（纯函数，可单测）。
        EngineArgsLabels.label(engine: engine, key: name, manifestLabel: def.label)
    }

    private var labelText: some View {
        Text(label)
            .font(.system(size: 12))
            .frame(width: 150, alignment: .leading)
    }
}
