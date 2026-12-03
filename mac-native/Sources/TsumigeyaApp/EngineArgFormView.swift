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
            // 按 `argsOpen` 显隐：只改图标不改内容就是假折叠（见 `localSection`）。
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
                MkxpzPerformanceHintView(engine: engine, gameArgs: gameArgs)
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
                // 引擎没装时要明确说，不是显示空白：空白会被理解成「这个引擎没有参数」。
                Label(L("这个引擎还没装，读不到参数定义。去「引擎管理」页装好后再回来。"),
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

// MARK: - mkxp-z 性能提示

/// 仅在开启已知易触发帧同步卡顿的组合时显示轻量提示，不干扰默认窗口模式。
struct MkxpzPerformanceHintView: View {
    let engine: String
    let gameArgs: [String: JSONValue]

    var body: some View {
        if engine == "mkxpz" {
            let fullscreen = gameArgs["fullscreen"]?.boolValue == true
            let vsync = gameArgs["vsync"]?.boolValue == true
            let syncRefresh = gameArgs["syncToRefreshrate"]?.boolValue == true
            if fullscreen {
                Label(
                    L("macOS 26 上全屏模式可能出现按键延迟或掉帧；如遇卡顿请改用窗口模式，或关闭「Metal 渲染后端」切换 OpenGL。"),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            } else if vsync && !syncRefresh {
                Label(
                    L("开启垂直同步时若感觉帧率偏低，可关闭垂直同步或同时启用「同步显示器刷新率」。"),
                    systemImage: "info.circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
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

    /// 数组参数的文本绑定（一行一项）。
    ///
    /// 一行一项而不是逗号分隔：`arguments` 里可能有空格（`C:\Program Files\...`），逗号分隔会逼用户自己加引号。
    /// 空行与首尾空白丢弃；全空写回 `nil`（不额外添加），而不是空数组。
    ///
    /// 直接读 `value.arrayValue`，不要走 `EngineArgs.arrayValue(for:in:)`：那个函数要完整字典，
    /// 为了复用去包 `["x": value]` 会因键名对不上而永远读回空。控件与测试共用这一处，避免解析规则分叉。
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
                editFormRow(label) {
                    Toggle("", isOn: booleanBinding).labelsHidden()
                }

            case .text:
                editFormRow(label) {
                    TextField("", text: Binding(
                        get: { value?.stringValue ?? "" },
                        set: { value = $0.isEmpty ? nil : .string($0) }
                    ))
                    .formFieldStyle()
                }

            case .integer:
                editFormRow(label) {
                    TextField("", value: Binding(
                        get: { value?.intValue ?? 0 },
                        set: { value = .int($0) }
                    ), format: .number)
                    .formFieldStyle()
                    .frame(width: 120, alignment: .leading)
                }

            case .float:
                editFormRow(label) {
                    TextField("", value: Binding(
                        get: { value?.doubleValue ?? 0 },
                        set: { value = .double($0) }
                    ), format: .number)
                    .formFieldStyle()
                    .frame(width: 120, alignment: .leading)
                }

            case .dropdown(let options):
                editFormRow(label) {
                    if let rich = EngineArgsOptions.options(engine: engine, key: name) {
                        Picker("", selection: Binding(
                            // 而 `JSONValue.int(0).stringValue` 是 nil → Picker 匹配不上任何 tag → 显示裸数字。
                            get: { EngineArgsOptions.normalizedValue(value)
                                    ?? rich.first?.value ?? "" },
                            // 写回时必须写 int：`MkxpzConfig.build` 用 `.int(rgssVersion)`，保持与 manifest 一致的 int 更安全。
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
                editFormRow(label) {
                    if versions.isEmpty {
                        // 没有可选版本时明确说，不是画一个空下拉。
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
                // 必须可编辑：`RTP` 与 `arguments` 会被启动流程真的读走（`MkxpzConfig.resolveRtp` / `WineRuntime.plan`），
                // 只画成只读文本等于这两个参数永远改不了。
                editFormRow(label) {
                    VStack(alignment: .leading, spacing: 3) {
                        TextField("", text: arrayTextBinding, axis: .vertical)
                            .formFieldStyle()
                            .lineLimit(1...6)
                            .font(.system(size: 11, design: .monospaced))
                        Text(L("一行一项；留空表示不额外添加。"))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }

            case .unsupported(let type):
                // 不静默跳过：跳过会让用户以为参数不存在。
                editFormRow(label) {
                    Text(String(format: L("不支持的类型「%@」（只读）"), "\(type ?? "?")"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    /// 布尔参数的当前值。
    /// 直接读 binding 再回落 schema 的 default，判据与 `EngineArgs.booleanValue(for:in:schema:)` 一致，
    /// 只是不经过「按 key 从字典取」那一步（这里没有整个字典，伪造一个会因键名对不上而取不到值）。改动任何一边都要同步另一边。
    private var booleanCurrentValue: Bool {
        if let v = value?.boolValue { return v }
        if let d = def.defaultValue?.boolValue { return d }
        return false
    }

    private var label: String {
        // 必须走翻译层，不能直接用 `def.label`（那是英文）。退化顺序：中文表 → manifest 的英文 label → 键名，
        // 判据在 `EngineArgsLabels.label(...)`。
        EngineArgsLabels.label(engine: engine, key: name, manifestLabel: def.label)
    }
}
