// 编辑页：改一个游戏的本地信息、引擎参数、分类归属。
//
// 契约：M5.0 S11（保存合一 + 区块重排）/ D61（参数表单精简）/ D26（手改值不被覆盖）
//
// ===== ⚠️ 「保存合一」是这一页的核心（U8）=====
//
// 原来有**两套保存**：本地信息一套、DLsite 元数据一套，
// 用户改了三处要点两次保存 —— 那是用户最不满意的地方。
//
// 本文件的做法：**全页一个保存按钮**。
// 所有改动先收在内存（staged），点保存时一次性写盘。
//
// ⚠️ 但有一个**例外**：分类归属**立刻落盘**。
//    因为它不属于「这个游戏的记录」（它在 library-meta.json 的 assignments 里，
//    是跨游戏的共享数据）。攒着等保存会让「取消编辑」时它已经被改了 ——
//    那比「改完不生效」更糟。
//
// 本地信息和作品信息分两次写入，各自成功后更新对应基线。
// 第二次写入失败时保留作品信息草稿，用户可以重试保存。
import SwiftUI
import TsumigeyaCore

struct GameEditView: View {
    let game: GameRecord
    /// 完成或确认放弃草稿时关闭编辑表单。
    var onDone: () -> Void = {}
    @Environment(AppStore.self) private var store: AppStore

    // ===== 展开状态（哪些区块是打开的）=====
    //
    // ⚠️ 默认只展开「本地信息」与「引擎参数」——
    //    用户改得最多的就是这两个。分类与诊断默认收起。
    @State private var localOpen = true
    @State private var argsOpen = true
    @State private var categoriesOpen = false
    /// 元数据区块默认**展开**。
    ///
    /// ⚠️ 早期设的是 `false`（理由是「有元数据之后才需要改」），
    ///    但那样用户进编辑页**看不到这个功能存在**（要自己点开才知道）。
    ///    有元数据时它是「你要改的东西」，没有时只显示一行提示 —— 都不占地方。
    @State private var metaOpen = true

    // ===== 暂存的编辑值（**点保存才落盘**）=====
    @State private var title: String = ""
    @State private var engine: String = ""
    @State private var gameArgs: [String: JSONValue] = [:]
    @State private var metaDraft: GameDlsiteMeta?
    @State private var metaListText: [String: String] = [:]
    @State private var argsByEngine: [String: [String: JSONValue]] = [:]

    // 基线不能直接读 game：第一步保存会发布新的 game，第二步仍可能失败。
    private struct Snapshot: Equatable {
        var title: String
        var engine: String
        var gameArgs: [String: JSONValue]
        var meta: GameDlsiteMeta?
    }

    @State private var original: Snapshot?
    @State private var loadedGameID: String?
    @State private var saveError: String?
    @State private var confirmsDiscard = false

    private var current: Snapshot {
        Snapshot(title: title, engine: engine, gameArgs: gameArgs, meta: metaDraft)
    }

    private var isDirty: Bool {
        guard let original else { return false }
        return current != original
    }

    var body: some View {
        Form {
            localSection
            metaSection
            argsSection
            categoriesSection
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                header
                Divider()
            }
            // ⚠️ 必须给背景色，否则 Form 的内容会透上来与 header 重叠
            .background(.bar)
        }
        .interactiveDismissDisabled(isDirty)
        .alert(L("放弃未保存的修改？"), isPresented: $confirmsDiscard) {
            Button(L("放弃修改"), role: .destructive, action: onDone)
            Button(L("继续编辑"), role: .cancel) {}
        } message: {
            Text(L("尚未保存的信息会丢失。分类归属为即时保存，不会撤销。"))
        }
        .onAppear {
            loadIfNeeded()
        }
        .onChange(of: game.id) { _, _ in
            loadIfNeeded()
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                if isDirty { confirmsDiscard = true }
                else { onDone() }
            } label: {
                Text(L("完成"))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Divider().frame(height: 16)

            Text(L("编辑游戏"))
                .font(.system(size: 15, weight: .semibold))
            Text(store.displayTitle(for: game))
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            if isDirty {
                Text(L("有未保存的改动"))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if let saveError {
                Label(saveError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }

            Button(L("还原")) {
                restore()
            }
            .disabled(!isDirty)

            Button(L("保存")) {
                save()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("s", modifiers: .command)
            .disabled(!isDirty)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: - 本地信息

    private var localSection: some View {
        Section {
            // ⚠️⚠️ **必须按 `localOpen` 显隐内容**（实测：
            //    「三角点了图标是变了，但并没有展开或收起」）。
            //
            //    早期只把 `isOpen` 传给 `headerRow` 用来切换 iconName ——
            //    于是**图标变了、内容一直显示**。那不是折叠，那是个假的折叠按钮。
            //
            //    ⚠️ 这类「只改装饰不改行为」的错误很难被截图发现（
            //       静态图里图标和内容都"正常"），只能靠用户点一下才知道。
            if localOpen {
            TextField(L("游戏名"), text: $title)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 10) {
                Text(L("引擎"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .leading)
                Picker("", selection: Binding(
                    get: { engine },
                    set: { switchEngine(to: $0) }
                )) {
                    ForEach(EngineRegistry.all, id: \.folder) { e in
                        Text(e.launchable ? e.name : String(format: L("%@（仅识别）"), "\(e.name)"))
                            .tag(e.folder)
                    }
                }
                .labelsHidden()
            }

            HStack(spacing: 10) {
                Text(L("路径"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .leading)
                Text(game.gamePath)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            // 路径更新走重新定位校验，不允许直接把任意文本当成有效入口。
            Text(L("要换路径，请在游戏详情的更多菜单中选择「重新定位游戏目录」。"))
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        } header: {
            headerRow(L("本地信息"), L("游戏名、引擎、路径"), isOpen: $localOpen)
        }
    }

    // MARK: - DLsite 元数据编辑

    /// 元数据编辑区块。
    ///
    /// ⚠️ **只在有元数据时显示区块内容**（没抓过就没有可改的东西）。
    ///    但仍显示标题行 —— 让用户知道「这里能改元数据」，
    ///    并给一个「去详情页抓取」的提示。
    private var metaSection: some View {
        Section {
            if metaOpen {
                if let meta = metaDraft {
                    metaEditFields(meta)
                } else {
                    Label(L("还没有作品信息。可先到详情页查找 DLsite，或选择其他游戏进行 AI 补全／手动填写。"),
                          systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            headerRow(L("作品信息"), L("标题 / 社团 / 简介（手改的值不会被刷新覆盖）"),
                      isOpen: $metaOpen)
        }
    }

    /// 元数据编辑字段。
    ///
    /// ⚠️⚠️ **用户改过的字段必须记进 `editedFields`**（D26）：
    ///    否则下次「刷新」时会被 DLsite 的值覆盖 —— 用户手改的值属于用户。
    ///
    /// ⚠️ **`rj` 不在可编辑列表里**（D25）：改 RJ 等于换一部作品，
    ///    那应该重新搜索/重新添加，而不是在编辑页手打。
    @ViewBuilder
    private func metaEditFields(_ meta: GameDlsiteMeta) -> some View {
        // 标题
        HStack(spacing: 10) {
            Text(L("标题"))
                .font(.callout).foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            TextField("", text: Binding(
                get: { meta.work.title ?? "" },
                set: { editMetaField("title", keyPath: \.title, value: $0) }
            ))
            .textFieldStyle(.roundedBorder)
        }

        // 社团
        HStack(spacing: 10) {
            Text(L("社团"))
                .font(.callout).foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            TextField("", text: Binding(
                get: { meta.work.circle ?? "" },
                set: { editMetaField("circle", keyPath: \.circle, value: $0) }
            ))
            .textFieldStyle(.roundedBorder)
        }

        // 简介（多行）
        VStack(alignment: .leading, spacing: 4) {
            Text(L("简介"))
                .font(.callout).foregroundStyle(.secondary)
            TextEditor(text: Binding(
                get: { meta.work.description ?? "" },
                set: { editMetaField("description", keyPath: \.description, value: $0) }
            ))
            .font(.system(size: 12))
            .frame(height: 90)
            .padding(4)
            .background(Color(nsColor: .textBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5)
                .strokeBorder(Color.secondary.opacity(0.25)))
        }

        DisclosureGroup(L("更多作品信息")) {
            metaTextField(L("发售日期"), field: "releaseDate", keyPath: \.releaseDate)
            metaTextField(L("系列"), field: "series", keyPath: \.series)
            metaListField(L("题材标签"), field: "tags", keyPath: \.tags)
            metaListField(L("语言代码"), field: "languages", keyPath: \.languages)
            metaListField(L("制作"), field: "creators", keyPath: \.creators)
            metaListField(L("配音"), field: "voiceActors", keyPath: \.voiceActors)
            metaTextField(L("原版系统"), field: "supportedSystems", keyPath: \.supportedSystems)
            Text(L("多项内容用顿号或逗号分隔；语言代码如 JPN、ENG、CHI_HANS。手动修改后刷新会保留。"))
                .font(.caption).foregroundStyle(.secondary)
        }

        // RJ（只读 —— 不可编辑，D25）
        HStack(spacing: 10) {
            Text("RJ")
                .font(.callout).foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            Text(meta.work.isExternal ? meta.work.sourceLabel : meta.work.rj)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
            Spacer()
            if !meta.editedFields.isEmpty {
                Text(String(format: L("已手改：%@"), "\(meta.editedFields.map(metadataFieldName).joined(separator: "、"))"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        Text(L("需要更换作品时，请在详情页选择「更换关联」，无需重新添加游戏。"))
            .font(.caption2)
            .foregroundStyle(.secondary)
    }

    private func metadataFieldName(_ field: String) -> String {
        ["title": L("标题"), "titleSub": L("副标题"), "circle": L("社团"), "description": L("简介"),
         "coverUrl": L("封面"), "workType": L("作品类型"), "ageRating": L("年龄分级"), "releaseDate": L("发售日期"),
         "series": L("系列"), "tags": L("标签"), "languages": L("语言"), "creators": L("制作"), "voiceActors": L("配音"),
         "supportedSystems": L("原版系统")][field] ?? L("其他字段")
    }

    private func metaTextField(_ title: String, field: String, keyPath: WritableKeyPath<DlsiteWork, String?>) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
            TextField("", text: Binding(
                get: { metaDraft?.work[keyPath: keyPath] ?? "" },
                set: { editMetaField(field, keyPath: keyPath, value: $0) }
            )).textFieldStyle(.roundedBorder)
        }
    }

    private func metaListField(_ title: String, field: String, keyPath: WritableKeyPath<DlsiteWork, [String]>) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
            TextField("", text: Binding(
                get: { metaListText[field] ?? metaDraft?.work[keyPath: keyPath].joined(separator: "、") ?? "" },
                set: { value in
                    metaListText[field] = value
                    guard var meta = metaDraft, let baseline = original?.meta else { return }
                    let values = value.components(separatedBy: CharacterSet(charactersIn: "、,，"))
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    meta.work[keyPath: keyPath] = values
                    if values == baseline.work[keyPath: keyPath] && !baseline.editedFields.contains(field) {
                        meta.editedFields.removeAll { $0 == field }
                    } else if !meta.editedFields.contains(field) { meta.editedFields.append(field) }
                    metaDraft = meta
                }
            )).textFieldStyle(.roundedBorder)
        }
    }

    // MARK: - 引擎参数

    private var argsSection: some View {
        Section {
            // ⚠️ 按 `argsOpen` 显隐（同 `localSection` 的注释：只改图标不改内容 = 假折叠）
            if argsOpen {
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
            headerRow(L("引擎参数"), L("与启动方式相关的设置"), isOpen: $argsOpen)
        }
    }

    // MARK: - 分类

    private var categoriesSection: some View {
        Section {
            if categoriesOpen { GameClassificationEditor(gameID: game.id) }
        } header: {
            headerRow(L("分类"), L("自动归类，手动调整立刻保存"), isOpen: $categoriesOpen)
        }
    }

    // MARK: - 区块标题（可折叠）

    private func headerRow(
        _ title: String, _ subtitle: String, isOpen: Binding<Bool>
    ) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { isOpen.wrappedValue.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isOpen.wrappedValue ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 草稿与保存

    private func loadIfNeeded() {
        // onAppear 可能再次触发，不能把保存失败后仍在编辑的草稿覆盖掉。
        guard loadedGameID != game.id else { return }
        original = Snapshot(
            title: game.gameTitle, engine: game.gameEngine,
            gameArgs: game.gameArgs ?? [:], meta: store.meta(for: game.id))
        loadedGameID = game.id
        restore()
    }

    private func restore() {
        guard let original else { return }
        title = original.title
        engine = original.engine
        gameArgs = original.gameArgs
        metaDraft = original.meta
        metaListText = [:]
        argsByEngine = [original.engine: original.gameArgs]
        saveError = nil
    }

    private func switchEngine(to newEngine: String) {
        guard newEngine != engine else { return }
        argsByEngine[engine] = gameArgs
        engine = newEngine
        // 参数键可能同名但语义不同，首次切换不能继承旧引擎的覆盖值。
        gameArgs = argsByEngine[newEngine] ?? [:]
    }

    private func editMetaField(
        _ field: String, keyPath: WritableKeyPath<DlsiteWork, String?>, value: String
    ) {
        guard var meta = metaDraft, let originalMeta = original?.meta else { return }
        let originalValue = originalMeta.work[keyPath: keyPath]
        // 撤销输入到原值时，同时撤销本次新增的手改标记；保留原有标记。
        if value == (originalValue ?? "") {
            meta.work[keyPath: keyPath] = originalValue
            if !originalMeta.editedFields.contains(field) {
                meta.editedFields.removeAll { $0 == field }
            }
        } else {
            meta.work[keyPath: keyPath] = value
            if !meta.editedFields.contains(field) {
                meta.editedFields.append(field)
            }
        }
        metaDraft = meta
    }

    private func save() {
        saveError = nil
        guard store.updateGame(
            id: game.id, title: title, engine: engine, gameArgs: gameArgs)
        else {
            saveError = store.lastAddGameError ?? L("保存失败")
            return
        }

        // 本地记录已落盘；若作品信息随后失败，还原也必须反映实际已保存的本地值。
        original?.title = title
        original?.engine = engine
        original?.gameArgs = gameArgs
        if let meta = metaDraft, meta != original?.meta {
            guard store.updateMeta(gameId: game.id, meta: meta) else {
                saveError = String(format: L("本地信息已保存；%@"), "\(store.lastAddGameError ?? "保存作品信息失败")")
                return
            }
        }
        original = current
        argsByEngine[engine] = gameArgs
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
