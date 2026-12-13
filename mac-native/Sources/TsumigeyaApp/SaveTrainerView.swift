import SwiftUI
import TsumigeyaCore

// MARK: - EasyRPG (.lsd) 存档修改器

struct EasyRPGSaveTrainerView: View {
    @Environment(AppStore.self) private var store: AppStore
    let game: GameRecord

    @State private var slots: [EasyRPGSaveSlot] = []
    @State private var selectedSlotID: String?
    @State private var saveData: EasyRPGSaveData?
    @State private var dbNames = EasyRPGSaveEditor.DatabaseNames.empty
    @State private var activeTab = "basic"
    @State private var searchText = ""
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    private var running: Bool { store.runningGames[game.id] != nil }
    private var gameFolder: URL { URL(fileURLWithPath: DetectPath.gameDirForFiles(game.gamePath), isDirectory: true) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerCard

            if let errorMessage {
                banner(text: errorMessage, isError: true)
            } else if let statusMessage {
                banner(text: statusMessage, isError: false)
            }

            if slots.isEmpty {
                ContentUnavailableView(
                    L("未找到 EasyRPG 存档"),
                    systemImage: "doc.text.magnifyingglass",
                    description: Text(L("请先在游戏中保存一次进度（生成 Save01.lsd 等文件），再点击刷新。"))
                )
                .padding(.vertical, 28)
            } else if saveData != nil {
                editorBody
            }
        }
        .onAppear { reloadSlots() }
        .onChange(of: selectedSlotID) { _, _ in loadSelectedSlot() }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "doc.badge.gearshape")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("EasyRPG 存档修改器"))
                        .font(.system(size: 14.5, weight: .semibold))
                    Text(L("直接编辑 .lsd 存档中的金钱、角色属性、物品、变量与开关；首次写回会自动保留 .tsumigeya-bak 备份。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("刷新")) { reloadSlots() }
                    .buttonStyle(.bordered)
            }

            HStack(spacing: 8) {
                if !slots.isEmpty {
                    Picker(L("存档槽"), selection: $selectedSlotID) {
                        ForEach(slots) { slot in
                            let suffix = slot.heroName.isEmpty ? "" : " · \(slot.heroName) Lv.\(slot.heroLevel)"
                            Text("\(slot.filename)\(suffix)").tag(Optional(slot.id))
                        }
                    }
                    .frame(maxWidth: 320)
                }
                Spacer()
                Button {
                    saveChanges()
                } label: {
                    Label(L("保存修改到存档"), systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .disabled(running || saveData == nil)
            }

            if running {
                Label(L("游戏正在运行，请先关闭游戏再写入存档。"), systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                Label(L("提示：也可在游戏详情「启动参数」中开启「内置调试模式（F9）」，游玩时按 F9 实时修改变量与开关。"), systemImage: "lightbulb")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke))
    }

    @ViewBuilder
    private var editorBody: some View {
        Picker("", selection: $activeTab) {
            Text(L("金钱与角色")).tag("basic")
            Text(L("物品")).tag("items")
            Text(L("变量")).tag("variables")
            Text(L("开关")).tag("switches")
        }
        .pickerStyle(.segmented)

        if activeTab == "basic" {
            basicSection
        } else if activeTab == "items" {
            itemsSection
        } else if activeTab == "variables" {
            variablesSection
        } else {
            switchesSection
        }
    }

    private var basicSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let data = saveData {
                HStack {
                    Text(L("持有金钱"))
                        .font(.callout.weight(.medium))
                    Spacer()
                    TextField("", value: Binding(
                        get: { saveData?.gold ?? 0 },
                        set: { saveData?.gold = max(0, $0) }
                    ), format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
                }
                .padding(12)
                .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke))

                ForEach(data.actors.indices, id: \.self) { idx in
                    let actor = data.actors[idx]
                    VStack(alignment: .leading, spacing: 8) {
                        Text(actor.name.isEmpty ? "#\(actor.id)" : "\(actor.name) (#\(actor.id))")
                            .font(.callout.weight(.semibold))
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            optionalIntField(title: L("等级"), value: Binding(
                                get: { saveData?.actors[idx].level },
                                set: { saveData?.actors[idx].level = $0 }
                            ))
                            optionalIntField(title: L("经验值"), value: Binding(
                                get: { saveData?.actors[idx].exp },
                                set: { saveData?.actors[idx].exp = $0 }
                            ))
                            optionalIntField(title: L("当前 HP"), value: Binding(
                                get: { saveData?.actors[idx].hp },
                                set: { saveData?.actors[idx].hp = $0 }
                            ))
                            optionalIntField(title: L("当前 MP"), value: Binding(
                                get: { saveData?.actors[idx].mp },
                                set: { saveData?.actors[idx].mp = $0 }
                            ))
                        }
                    }
                    .padding(12)
                    .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke))
                }
            }
        }
    }

    private var itemsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(L("搜索物品名称或编号…"), text: $searchText)
                .textFieldStyle(.roundedBorder)

            if let data = saveData {
                let filtered = data.items.indices.filter { idx in
                    let item = data.items[idx]
                    return searchText.isEmpty
                        || item.name.localizedCaseInsensitiveContains(searchText)
                        || "\(item.itemID)".contains(searchText)
                }
                if filtered.isEmpty {
                    Text(L("当前存档没有匹配的持有物品。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                } else {
                    ForEach(filtered.prefix(150), id: \.self) { idx in
                        let item = data.items[idx]
                        HStack {
                            Text("#\(item.itemID) \(item.name.isEmpty ? L("未命名物品") : item.name)")
                                .font(.callout)
                            Spacer()
                            Stepper(
                                value: Binding(
                                    get: { saveData?.items[idx].count ?? 0 },
                                    set: { saveData?.items[idx].count = max(0, min(99, $0)) }
                                ),
                                in: 0...99
                            ) {
                                Text("\(item.count)")
                                    .font(.system(.callout, design: .monospaced))
                                    .frame(width: 34, alignment: .trailing)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
    }

    private var variablesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(L("搜索变量名称或编号…"), text: $searchText)
                .textFieldStyle(.roundedBorder)

            if let data = saveData {
                let filtered = data.variables.indices.filter { idx in
                    let v = data.variables[idx]
                    if searchText.isEmpty {
                        return v.value != 0 || !v.name.isEmpty
                    }
                    return v.name.localizedCaseInsensitiveContains(searchText) || "\(v.id)".contains(searchText)
                }
                ForEach(filtered.prefix(150), id: \.self) { idx in
                    let v = data.variables[idx]
                    HStack {
                        Text(String(format: "#%04d %@", v.id, v.name))
                            .font(.system(.caption, design: .monospaced))
                            .lineLimit(1)
                        Spacer()
                        TextField("", value: Binding(
                            get: { Int(saveData?.variables[idx].value ?? 0) },
                            set: { saveData?.variables[idx].value = Int32(clamping: $0) }
                        ), format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 110)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }

    private var switchesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(L("搜索开关名称或编号…"), text: $searchText)
                .textFieldStyle(.roundedBorder)

            if let data = saveData {
                let filtered = data.switches.indices.filter { idx in
                    let sw = data.switches[idx]
                    if searchText.isEmpty {
                        return sw.value || !sw.name.isEmpty
                    }
                    return sw.name.localizedCaseInsensitiveContains(searchText) || "\(sw.id)".contains(searchText)
                }
                ForEach(filtered.prefix(150), id: \.self) { idx in
                    let sw = data.switches[idx]
                    Toggle(isOn: Binding(
                        get: { saveData?.switches[idx].value ?? false },
                        set: { saveData?.switches[idx].value = $0 }
                    )) {
                        Text(String(format: "#%04d %@", sw.id, sw.name))
                            .font(.system(.caption, design: .monospaced))
                            .lineLimit(1)
                    }
                    .toggleStyle(.switch)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }

    private func optionalIntField(title: String, value: Binding<Int?>) -> some View {
        HStack {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Spacer()
            TextField("-", value: Binding(
                get: { value.wrappedValue ?? 0 },
                set: { value.wrappedValue = max(0, $0) }
            ), format: .number)
            .textFieldStyle(.roundedBorder)
            .frame(width: 88)
        }
    }

    private func banner(text: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .red : .green)
            Text(text).font(.callout).textSelection(.enabled)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((isError ? Color.red : Color.green).opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func reloadSlots() {
        errorMessage = nil
        statusMessage = nil
        dbNames = EasyRPGSaveEditor.loadDatabaseNames(in: gameFolder)
        slots = EasyRPGSaveEditor.listSlots(in: gameFolder)
        if selectedSlotID == nil || !slots.contains(where: { $0.id == selectedSlotID }) {
            selectedSlotID = slots.first?.id
        }
        loadSelectedSlot()
    }

    private func loadSelectedSlot() {
        guard let slot = slots.first(where: { $0.id == selectedSlotID }) else {
            saveData = nil
            return
        }
        do {
            saveData = try EasyRPGSaveEditor.load(url: slot.url, names: dbNames)
            errorMessage = nil
        } catch {
            saveData = nil
            errorMessage = error.localizedDescription
        }
    }

    private func saveChanges() {
        guard let saveData else { return }
        do {
            try EasyRPGSaveEditor.save(saveData, running: running)
            errorMessage = nil
            statusMessage = String(format: L("已保存到 %@（首次修改已自动备份原件）。"), saveData.url.lastPathComponent)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - NScripter (gloval.sav) 存档变量修改器

struct NScripterSaveTrainerView: View {
    @Environment(AppStore.self) private var store: AppStore
    let game: GameRecord

    @State private var globalSave: NScripterGlobalSave?
    @State private var searchText = ""
    @State private var onlyNonEmpty = true
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    private var running: Bool { store.runningGames[game.id] != nil }
    private var gameFolder: URL { URL(fileURLWithPath: DetectPath.gameDirForFiles(game.gamePath), isDirectory: true) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "slider.horizontal.below.rectangle")
                        .font(.system(size: 17, weight: .semibold))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("NScripter 存档变量修改器"))
                            .font(.system(size: 14.5, weight: .semibold))
                        Text(L("读取 gloval.sav 中的全局变量（%n 整数与 $n 文本），并自动关联脚本中的别名定义。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L("刷新")) { reload() }
                        .buttonStyle(.bordered)
                }

                HStack(spacing: 10) {
                    TextField(L("搜索变量编号、别名或文本…"), text: $searchText)
                        .textFieldStyle(.roundedBorder)
                    Toggle(L("仅看非零 / 有别名"), isOn: $onlyNonEmpty)
                        .toggleStyle(.checkbox)
                    Button {
                        saveChanges()
                    } label: {
                        Label(L("保存修改"), systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(running || globalSave == nil)
                }

                if running {
                    Label(L("游戏正在运行，请先关闭游戏再写入存档。"), systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .padding(14)
            .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke))

            if let errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(errorMessage).font(.callout)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if let statusMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(statusMessage).font(.callout)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if let save = globalSave {
                let indices = save.entries.indices.filter { idx in
                    let item = save.entries[idx]
                    if !searchText.isEmpty {
                        return "\(item.index)".contains(searchText)
                            || item.alias.localizedCaseInsensitiveContains(searchText)
                            || item.strValue.localizedCaseInsensitiveContains(searchText)
                    }
                    return !onlyNonEmpty || item.numValue != 0 || !item.strValue.isEmpty || !item.alias.isEmpty
                }
                if indices.isEmpty {
                    Text(L("没有匹配的全局变量。可取消「仅看非零 / 有别名」以查看全部变量槽。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 16)
                } else {
                    ForEach(indices.prefix(150), id: \.self) { idx in
                        let item = save.entries[idx]
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("%\(item.index)" + (item.alias.isEmpty ? "" : " (\(item.alias))"))
                                    .font(.system(.caption, design: .monospaced).weight(.medium))
                                if !item.strValue.isEmpty {
                                    Text("$\(item.index)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(minWidth: 120, alignment: .leading)

                            TextField("0", value: Binding(
                                get: { Int(globalSave?.entries[idx].numValue ?? 0) },
                                set: { globalSave?.entries[idx].numValue = Int32(clamping: $0) }
                            ), format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 100)

                            TextField(L("文本值（可选）"), text: Binding(
                                get: { globalSave?.entries[idx].strValue ?? "" },
                                set: {
                                    globalSave?.entries[idx].strValue = $0
                                    globalSave?.entries[idx].hasString = !$0.isEmpty
                                }
                            ))
                            .textFieldStyle(.roundedBorder)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            } else if errorMessage == nil {
                ContentUnavailableView(
                    L("未找到 gloval.sav"),
                    systemImage: "doc.text.magnifyingglass",
                    description: Text(L("请先在游戏中存档一次，若作品启用了全局变量会自动生成 gloval.sav。"))
                )
                .padding(.vertical, 28)
            }
        }
        .onAppear { reload() }
    }

    private func reload() {
        errorMessage = nil
        statusMessage = nil
        guard let url = NScripterSaveEditor.locateGlobalSave(in: gameFolder) else {
            globalSave = nil
            return
        }
        let aliases = NScripterSaveEditor.extractAliases(in: gameFolder)
        let enc = ONSRuntime.resolveEncoding(
            gameArgs: game.gameArgs ?? [:],
            folder: gameFolder.path,
            readFile: { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
        )
        do {
            globalSave = try NScripterSaveEditor.loadGlobalSave(url: url, aliases: aliases, encoding: enc)
        } catch {
            globalSave = nil
            errorMessage = error.localizedDescription
        }
    }

    private func saveChanges() {
        guard let globalSave else { return }
        do {
            try NScripterSaveEditor.save(globalSave, running: running)
            errorMessage = nil
            statusMessage = String(format: L("已保存到 %@（首次修改已自动备份原件）。"), globalSave.url.lastPathComponent)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
