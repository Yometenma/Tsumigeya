import SwiftUI
import TsumigeyaCore

// MARK: - iOS EasyRPG (.lsd) 存档修改器

struct IOSEasyRPGSaveTrainerView: View {
    let game: GameRecord
    let isRunning: Bool

    @State private var slots: [EasyRPGSaveSlot] = []
    @State private var selectedSlotID: String?
    @State private var saveData: EasyRPGSaveData?
    @State private var dbNames = EasyRPGSaveEditor.DatabaseNames.empty
    @State private var activeTab = "basic"
    @State private var searchText = ""
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    private var gameFolder: URL { URL(fileURLWithPath: DetectPath.gameDirForFiles(game.gamePath), isDirectory: true) }

    var body: some View {
        Group {
            Section(L("存档槽")) {
                if slots.isEmpty {
                    Text(L("未找到 .lsd 存档文件，请先在游戏中保存一次进度。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Picker(L("选择存档"), selection: $selectedSlotID) {
                        ForEach(slots) { slot in
                            let suffix = slot.heroName.isEmpty ? "" : " · \(slot.heroName) Lv.\(slot.heroLevel)"
                            Text("\(slot.filename)\(suffix)").tag(Optional(slot.id))
                        }
                    }
                    Button {
                        saveChanges()
                    } label: {
                        Label(L("保存修改到存档"), systemImage: "square.and.arrow.down")
                    }
                    .disabled(isRunning || saveData == nil)
                }
            }

            if let errorMessage {
                Section { Text(errorMessage).font(.footnote).foregroundStyle(.red) }
            } else if let statusMessage {
                Section { Text(statusMessage).font(.footnote).foregroundStyle(.green) }
            }

            if saveData != nil {
                Section {
                    Picker(L("编辑项"), selection: $activeTab) {
                        Text(L("金钱/角色")).tag("basic")
                        Text(L("物品")).tag("items")
                        Text(L("变量")).tag("variables")
                        Text(L("开关")).tag("switches")
                    }
                    .pickerStyle(.segmented)
                }

                if activeTab == "basic" {
                    basicSections
                } else if activeTab == "items" {
                    itemsSection
                } else if activeTab == "variables" {
                    variablesSection
                } else {
                    switchesSection
                }
            }
        }
        .onAppear { reloadSlots() }
        .onChange(of: selectedSlotID) { _, _ in loadSelectedSlot() }
    }

    @ViewBuilder
    private var basicSections: some View {
        if let data = saveData {
            Section(L("金钱")) {
                HStack {
                    Text(L("持有金钱"))
                    Spacer()
                    TextField("0", value: Binding(
                        get: { saveData?.gold ?? 0 },
                        set: { saveData?.gold = max(0, $0) }
                    ), format: .number)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 110)
                }
            }
            ForEach(data.actors.indices, id: \.self) { idx in
                let actor = data.actors[idx]
                Section(actor.name.isEmpty ? "#\(actor.id)" : "\(actor.name) (#\(actor.id))") {
                    numberRow(L("等级"), value: Binding(
                        get: { saveData?.actors[idx].level ?? 0 },
                        set: { saveData?.actors[idx].level = max(0, $0) }
                    ))
                    numberRow(L("经验值"), value: Binding(
                        get: { saveData?.actors[idx].exp ?? 0 },
                        set: { saveData?.actors[idx].exp = max(0, $0) }
                    ))
                    numberRow(L("当前 HP"), value: Binding(
                        get: { saveData?.actors[idx].hp ?? 0 },
                        set: { saveData?.actors[idx].hp = max(0, $0) }
                    ))
                    numberRow(L("当前 MP"), value: Binding(
                        get: { saveData?.actors[idx].mp ?? 0 },
                        set: { saveData?.actors[idx].mp = max(0, $0) }
                    ))
                }
            }
        }
    }

    @ViewBuilder
    private var itemsSection: some View {
        Section(L("持有物品")) {
            TextField(L("搜索物品…"), text: $searchText)
            if let data = saveData {
                let filtered = data.items.indices.filter { idx in
                    let item = data.items[idx]
                    return searchText.isEmpty || item.name.localizedCaseInsensitiveContains(searchText) || "\(item.itemID)".contains(searchText)
                }
                ForEach(filtered.prefix(100), id: \.self) { idx in
                    let item = data.items[idx]
                    Stepper(
                        value: Binding(
                            get: { saveData?.items[idx].count ?? 0 },
                            set: { saveData?.items[idx].count = max(0, min(99, $0)) }
                        ),
                        in: 0...99
                    ) {
                        HStack {
                            Text("#\(item.itemID) \(item.name.isEmpty ? L("未命名物品") : item.name)")
                            Spacer()
                            Text("\(item.count)").foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var variablesSection: some View {
        Section(L("游戏变量")) {
            TextField(L("搜索变量名称或编号…"), text: $searchText)
            if let data = saveData {
                let filtered = data.variables.indices.filter { idx in
                    let v = data.variables[idx]
                    if searchText.isEmpty { return v.value != 0 || !v.name.isEmpty }
                    return v.name.localizedCaseInsensitiveContains(searchText) || "\(v.id)".contains(searchText)
                }
                ForEach(filtered.prefix(100), id: \.self) { idx in
                    let v = data.variables[idx]
                    numberRow(String(format: "#%04d %@", v.id, v.name), value: Binding(
                        get: { Int(saveData?.variables[idx].value ?? 0) },
                        set: { saveData?.variables[idx].value = Int32(clamping: $0) }
                    ))
                }
            }
        }
    }

    @ViewBuilder
    private var switchesSection: some View {
        Section(L("游戏开关")) {
            TextField(L("搜索开关名称或编号…"), text: $searchText)
            if let data = saveData {
                let filtered = data.switches.indices.filter { idx in
                    let sw = data.switches[idx]
                    if searchText.isEmpty { return sw.value || !sw.name.isEmpty }
                    return sw.name.localizedCaseInsensitiveContains(searchText) || "\(sw.id)".contains(searchText)
                }
                ForEach(filtered.prefix(100), id: \.self) { idx in
                    let sw = data.switches[idx]
                    Toggle(String(format: "#%04d %@", sw.id, sw.name), isOn: Binding(
                        get: { saveData?.switches[idx].value ?? false },
                        set: { saveData?.switches[idx].value = $0 }
                    ))
                }
            }
        }
    }

    private func numberRow(_ title: String, value: Binding<Int>) -> some View {
        HStack {
            Text(title).lineLimit(1)
            Spacer()
            TextField("0", value: value, format: .number)
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .frame(width: 96)
        }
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
        } catch {
            saveData = nil
            errorMessage = error.localizedDescription
        }
    }

    private func saveChanges() {
        guard let saveData else { return }
        do {
            try EasyRPGSaveEditor.save(saveData, running: isRunning)
            errorMessage = nil
            statusMessage = L("已保存到 %@（首次修改已自动备份原件）。", saveData.url.lastPathComponent)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - iOS NScripter (gloval.sav) 存档变量修改器

struct IOSNScripterSaveTrainerView: View {
    let game: GameRecord
    let isRunning: Bool

    @State private var globalSave: NScripterGlobalSave?
    @State private var searchText = ""
    @State private var onlyNonEmpty = true
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    private var gameFolder: URL { URL(fileURLWithPath: DetectPath.gameDirForFiles(game.gamePath), isDirectory: true) }

    var body: some View {
        Group {
            Section(L("NScripter 全局变量")) {
                if globalSave == nil && errorMessage == nil {
                    Text(L("未找到 gloval.sav，请先在游戏中保存一次进度。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    TextField(L("搜索变量编号或别名…"), text: $searchText)
                    Toggle(L("仅看非零 / 有别名"), isOn: $onlyNonEmpty)
                    Button {
                        saveChanges()
                    } label: {
                        Label(L("保存修改到 gloval.sav"), systemImage: "square.and.arrow.down")
                    }
                    .disabled(isRunning || globalSave == nil)
                }
            }

            if let errorMessage {
                Section { Text(errorMessage).font(.footnote).foregroundStyle(.red) }
            } else if let statusMessage {
                Section { Text(statusMessage).font(.footnote).foregroundStyle(.green) }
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
                Section(L("变量列表（显示前 100 项）")) {
                    ForEach(indices.prefix(100), id: \.self) { idx in
                        let item = save.entries[idx]
                        HStack {
                            Text("%\(item.index)" + (item.alias.isEmpty ? "" : " (\(item.alias))"))
                                .font(.system(.footnote, design: .monospaced))
                            Spacer()
                            TextField("0", value: Binding(
                                get: { Int(globalSave?.entries[idx].numValue ?? 0) },
                                set: { globalSave?.entries[idx].numValue = Int32(clamping: $0) }
                            ), format: .number)
                            .keyboardType(.numbersAndPunctuation)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 96)
                        }
                    }
                }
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
            try NScripterSaveEditor.save(globalSave, running: isRunning)
            errorMessage = nil
            statusMessage = L("已保存到 %@（首次修改已自动备份原件）。", globalSave.url.lastPathComponent)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
