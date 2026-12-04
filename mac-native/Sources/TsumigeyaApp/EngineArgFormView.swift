// 引擎参数表单：读引擎 manifest 的 schema，把 gameArgs 渲染成可编辑控件。
// 同时支持编辑页原生表单样式（.form）与详情页卡片设置行样式（.card），
// 控件判据保持单一实现（见 `EngineArgRowTests`）。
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

/// 仅在开启已知易触发帧率或速度异常的组合时显示轻量提示，不干扰默认配置。
struct MkxpzPerformanceHintView: View {
    let engine: String
    let gameArgs: [String: JSONValue]

    static func hasWarning(engine: String, gameArgs: [String: JSONValue]) -> Bool {
        guard engine == "mkxpz" else { return false }
        let preferMetal = gameArgs["preferMetalRenderer"]?.boolValue ?? true
        let syncRefresh = gameArgs["syncToRefreshrate"]?.boolValue == true
        return !preferMetal || syncRefresh
    }

    var body: some View {
        if engine == "mkxpz" {
            let preferMetal = gameArgs["preferMetalRenderer"]?.boolValue ?? true
            let syncRefresh = gameArgs["syncToRefreshrate"]?.boolValue == true
            if !preferMetal {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text(L("关闭 Metal 后 OpenGL 帧率稳定性较差，且会自动禁用「同步显示器刷新率」以防倍速失控；建议保持开启 Metal。"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.orange.opacity(0.22)))
            } else if syncRefresh {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 1)
                    Text(L("在高刷新率（如 120Hz ProMotion）屏幕上启用「同步显示器刷新率」可能导致游戏倍速；如速度异常请关闭。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
            }
        }
    }
}

// MARK: - 一个引擎参数行

struct EngineArgRow: View {
    enum Presentation {
        /// 编辑页 `Form(.grouped)` 内的紧凑表单行。
        case form
        /// 详情页启动配置卡片内的可读设置行（主标题 + 白话副标 + 右对齐控件）。
        case card
    }

    let name: String
    let def: GameArgDef
    /// 引擎 folder（翻译参数名与取白话说明要用）。
    let engine: String
    @Binding var value: JSONValue?
    let availableVersions: [String]
    var presentation: Presentation = .form
    var isDisabled: Bool = false
    /// Wine `executable` 行在卡片模式下可内联触发选择文件弹窗。
    var onBrowseExecutable: (() -> Void)? = nil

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
    /// 一行一项而不是逗号分隔：`arguments` 里可能有空格（`C:\Program Files\...`）。
    /// 空行与首尾空白丢弃；全空写回 `nil`（不额外添加），而不是空数组。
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
        switch presentation {
        case .form:
            formLayout
        case .card:
            cardLayout
        }
    }

    // MARK: - 卡片设置行布局（详情页「启动配置」）

    @ViewBuilder
    private var cardLayout: some View {
        switch control {
        case .array:
            VStack(alignment: .leading, spacing: 8) {
                titleBlock
                TextField("", text: arrayTextBinding, axis: .vertical)
                    .formFieldStyle()
                    .lineLimit(2...6)
                    .font(.system(size: 11.5, design: .monospaced))
                    .disabled(isDisabled)
                Text(L("一行一项；留空表示不额外添加。"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 2)

        case .text where engine == "wine" && name == "executable":
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 12) {
                    titleBlock
                    Spacer(minLength: 8)
                    if let onBrowseExecutable {
                        Button(L("选择程序…"), action: onBrowseExecutable)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(isDisabled)
                    }
                }
                TextField(L("自动识别游戏目录中的主程序"), text: textBinding)
                    .formFieldStyle()
                    .font(.system(size: 12, design: .monospaced))
                    .disabled(isDisabled)
            }
            .padding(.vertical, 2)

        case .text:
            VStack(alignment: .leading, spacing: 8) {
                titleBlock
                TextField("", text: textBinding)
                    .formFieldStyle()
                    .disabled(isDisabled)
            }
            .padding(.vertical, 2)

        default:
            HStack(alignment: .center, spacing: 16) {
                titleBlock
                Spacer(minLength: 12)
                cardTrailingControl
                    .disabled(isDisabled)
            }
            .padding(.vertical, 2)
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
            if let hint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var cardTrailingControl: some View {
        switch control {
        case .boolean:
            Toggle("", isOn: booleanBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)

        case .integer:
            TextField("", value: intBinding, format: .number)
                .formFieldStyle()
                .frame(width: 100)

        case .float:
            TextField("", value: floatBinding, format: .number)
                .formFieldStyle()
                .frame(width: 100)

        case .dropdown(let options):
            dropdownPicker(options: options)
                .frame(minWidth: 160, maxWidth: 240, alignment: .trailing)

        case .multiVersion(let versions):
            if versions.isEmpty {
                Text(L("磁盘上还没有可选版本"))
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                multiVersionPicker(versions: versions)
                    .frame(minWidth: 130, maxWidth: 200, alignment: .trailing)
            }

        case .unsupported(let type):
            Text(String(format: L("不支持的类型「%@」（只读）"), "\(type ?? "?")"))
                .font(.caption)
                .foregroundStyle(.orange)

        case .text, .array:
            EmptyView()
        }
    }

    // MARK: - 原生表单行布局（编辑页）

    private var formLayout: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch control {
            case .boolean:
                editFormRow(label) {
                    Toggle("", isOn: booleanBinding).labelsHidden()
                }

            case .text:
                editFormRow(label) {
                    TextField("", text: textBinding)
                        .formFieldStyle()
                }

            case .integer:
                editFormRow(label) {
                    TextField("", value: intBinding, format: .number)
                        .formFieldStyle()
                        .frame(width: 120, alignment: .leading)
                }

            case .float:
                editFormRow(label) {
                    TextField("", value: floatBinding, format: .number)
                        .formFieldStyle()
                        .frame(width: 120, alignment: .leading)
                }

            case .dropdown(let options):
                editFormRow(label) {
                    dropdownPicker(options: options)
                }

            case .multiVersion(let versions):
                editFormRow(label) {
                    if versions.isEmpty {
                        Text(L("磁盘上还没有可选版本"))
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        multiVersionPicker(versions: versions)
                    }
                }

            case .array:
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
                editFormRow(label) {
                    Text(String(format: L("不支持的类型「%@」（只读）"), "\(type ?? "?")"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    // MARK: - 共享绑定与选择器

    private var textBinding: Binding<String> {
        Binding(
            get: { value?.stringValue ?? "" },
            set: { value = $0.isEmpty ? nil : .string($0) }
        )
    }

    private var intBinding: Binding<Int> {
        Binding(
            get: { value?.intValue ?? 0 },
            set: { value = .int($0) }
        )
    }

    private var floatBinding: Binding<Double> {
        Binding(
            get: { value?.doubleValue ?? 0 },
            set: { value = .double($0) }
        )
    }

    /// 多版本选择绑定：空字符串（schema 默认值 `""`）与 `nil` 同等视为「未指定」，回落到最新已装版本，
    /// 避免 Picker 因 selection 为 `""` 匹配不到任何 tag 而显示空白框。
    func multiVersionBinding(versions: [String]) -> Binding<String> {
        Binding(
            get: {
                if let current = value?.stringValue, !current.isEmpty {
                    return current
                }
                return versions.last ?? ""
            },
            set: { value = .string($0) }
        )
    }

    @ViewBuilder
    private func multiVersionPicker(versions: [String]) -> some View {
        let selected = multiVersionBinding(versions: versions).wrappedValue
        Picker("", selection: multiVersionBinding(versions: versions)) {
            ForEach(versions, id: \.self) { Text($0).tag($0) }
            if !selected.isEmpty && !versions.contains(selected) {
                Text(String(format: L("未安装（%@）"), selected)).tag(selected)
            }
        }
        .labelsHidden()
    }

    @ViewBuilder
    private func dropdownPicker(options: [String]) -> some View {
        if let rich = EngineArgsOptions.options(engine: engine, key: name) {
            Picker("", selection: Binding(
                get: { EngineArgsOptions.normalizedValue(value) ?? rich.first?.value ?? "" },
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

    /// 布尔参数的当前值，与 `EngineArgs.booleanValue(for:in:schema:)` 保持一致。
    private var booleanCurrentValue: Bool {
        if let v = value?.boolValue { return v }
        if let d = def.defaultValue?.boolValue { return d }
        return false
    }

    private var label: String {
        EngineArgsLabels.label(engine: engine, key: name, manifestLabel: def.label)
    }

    private var hint: String? {
        EngineArgsLabels.hint(engine: engine, key: name)
    }
}
