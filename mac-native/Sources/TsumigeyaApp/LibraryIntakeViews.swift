import SwiftUI
import AppKit
import TsumigeyaCore

struct BatchImportView: View {
    @Environment(AppStore.self) private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let initialRootFolder: String?

    @State private var candidates: [LibraryIntake.Candidate]
    @State private var selected: Set<String> = []
    @State private var hideExisting = false
    @State private var scanTask: Task<Void, Never>?
    @State private var scanToken: UUID?
    @State private var summary = L("选择存放游戏的目录，扫描后勾选确认，不会自动添加或联网关联作品。")
    @State private var warnings: [String] = []
    @State private var error: String?
    @State private var didAutoScan = false

    init(previewCandidates: [LibraryIntake.Candidate] = [], initialRootFolder: String? = nil) {
        _candidates = State(initialValue: previewCandidates)
        self.initialRootFolder = initialRootFolder
    }

    private var selectableIDs: [String] {
        candidates.compactMap { candidate in
            store.intakeConflict(candidate) == nil ? candidate.id : nil
        }
    }

    private var visibleCandidates: [Binding<LibraryIntake.Candidate>] {
        $candidates.filter { binding in
            !hideExisting || store.intakeConflict(binding.wrappedValue) == nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("批量入库")).font(.title2.bold())
                Spacer()
                if scanToken != nil {
                    ProgressView().controlSize(.small)
                    Button(L("取消扫描")) { cancelScan() }
                        .buttonStyle(.bordered)
                } else {
                    Button(L("选择目录并扫描…")) { chooseRoot() }
                        .buttonStyle(.bordered)
                }
            }
            Text(summary).font(.callout).foregroundStyle(.secondary)
            Text(L("最多向下扫描三层、2000 个目录、200 个候选；命中后不再深入。无法识别的游戏请使用单个添加。"))
                .font(.caption).foregroundStyle(.secondary)

            if !candidates.isEmpty && scanToken == nil {
                HStack(spacing: 10) {
                    Button(L("全选可用项")) {
                        selected = Set(selectableIDs)
                    }
                    .controlSize(.small)
                    .disabled(selectableIDs.isEmpty)

                    Button(L("取消全选")) {
                        selected.removeAll()
                    }
                    .controlSize(.small)
                    .disabled(selected.isEmpty)

                    Spacer()

                    Toggle(L("隐藏已入库项"), isOn: $hideExisting)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }
            }

            if !warnings.isEmpty {
                DisclosureGroup(String(format: L("有 %@ 处目录无法读取"), "\(warnings.count)")) {
                    ScrollView { Text(warnings.joined(separator: "\n")).font(.caption).textSelection(.enabled) }
                        .frame(maxHeight: 80)
                }
            }

            List {
                ForEach(visibleCandidates) { $candidate in
                    let conflict = store.intakeConflict(candidate)
                    HStack(alignment: .top, spacing: 12) {
                        Toggle(L("选择游戏"), isOn: Binding(
                            get: { selected.contains(candidate.id) },
                            set: { if $0 { selected.insert(candidate.id) } else { selected.remove(candidate.id) } }
                        ))
                        .labelsHidden()
                        .disabled(conflict != nil || scanToken != nil)
                        VStack(alignment: .leading, spacing: 5) {
                            TextField(L("游戏名"), text: $candidate.title)
                                .formFieldStyle()
                                .disabled(scanToken != nil || conflict != nil)
                            Text(candidate.folder).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(2).textSelection(.enabled)
                            if candidate.engine == "wine" {
                                Picker(L("Windows 启动文件"), selection: $candidate.entryPath) {
                                    Text(L("请选择启动文件")).tag("")
                                    ForEach(WineRuntime.executables(in: candidate.folder), id: \.self) { file in
                                        Text((file as NSString).lastPathComponent).tag(file)
                                    }
                                }
                                .disabled(scanToken != nil || conflict != nil)
                            }
                            if let conflict { Text(conflict).font(.caption).foregroundStyle(.orange) }
                        }
                        let definition = EngineRegistry.find(folder: candidate.engine)
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(definition?.name ?? candidate.engine).font(.caption)
                            Text(definition?.launchable == false ? L("仅识别，无法直接启动") :
                                 (store.isEngineInstalled(candidate.engine) ? L("运行时已安装") : L("入库后需安装运行时")))
                                .font(.caption2).foregroundStyle(.secondary)
                        }.frame(width: 145, alignment: .trailing)
                    }.padding(.vertical, 6)
                }
            }
            .overlay {
                if candidates.isEmpty && scanToken == nil { Text(L("尚无候选游戏")).foregroundStyle(.secondary) }
            }
            if let error { Text(error).font(.callout).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Button(L("取消")) {
                    cancelScan(); dismiss()
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button(String(format: L("添加所选（%@）"), "\(selected.count)")) {
                    let chosen = candidates.filter { selected.contains($0.id) }
                    if store.addBatch(chosen) { dismiss() }
                    else { error = store.lastAddGameError }
                }
                .buttonStyle(.borderedProminent)
                .disabled(selected.isEmpty || scanToken != nil)
            }
        }
        .padding(22)
        .frame(width: 780, height: 590)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            if !didAutoScan, let folder = initialRootFolder, !folder.isEmpty {
                didAutoScan = true
                store.pendingBatchScanFolder = nil
                startScan(folder: folder)
            }
        }
        .onDisappear { scanTask?.cancel() }
    }

    private func chooseRoot() {
        let panel = NSOpenPanel()
        panel.title = L("选择游戏集合目录")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let root = panel.url else { return }
        startScan(folder: root.path)
    }

    private func startScan(folder: String) {
        selected.removeAll(); candidates.removeAll(); warnings.removeAll(); error = nil
        let token = UUID(); scanToken = token
        summary = L("正在扫描…")
        scanTask = Task { @MainActor in
            do {
                let result = try await store.scanGames(folder: folder)
                guard !Task.isCancelled, scanToken == token else { return }
                candidates = result.candidates; warnings = result.warnings
                let skipped = result.skippedUninstalled > 0
                    ? String(format: L("已按设置跳过 %@ 个引擎尚未安装的游戏。"), "\(result.skippedUninstalled)")
                    : ""
                summary = String(format: L("已检查 %@ 个目录，找到 %@ 个候选。"), "\(result.visited)", "\(candidates.count)") +
                    skipped +
                    (result.limited ? L("已达到扫描范围或数量上限，结果可能不完整，可选择更小的目录继续。") : L("请核对引擎并逐项勾选。"))
            } catch {
                guard !Task.isCancelled, scanToken == token else { return }
                self.error = String(format: L("扫描失败：%@"), "\(error)")
                summary = L("扫描未完成，未添加任何游戏。")
            }
            scanToken = nil; scanTask = nil
        }
    }

    private func cancelScan() {
        scanTask?.cancel(); scanTask = nil; scanToken = nil
        summary = L("扫描已取消，未添加任何游戏。")
    }
}

struct RelocateGameView: View {
    @Environment(AppStore.self) private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var expected: GameRecord
    @State private var candidate: LibraryIntake.Candidate?
    @State private var confirmed = false
    @State private var error: String?

    init(game: GameRecord) { _expected = State(initialValue: game) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("重新定位游戏目录")).font(.title2.bold())
            Text(expected.gameTitle).font(.headline).lineLimit(2)
            Text(String(format: L("原路径：%@"), "\(DetectPath.gameDirForFiles(expected.gamePath))"))
                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            Text(L("选择移动后的同一游戏目录。只更新路径，保留作品信息、分类、游玩记录和启动参数；不会移动游戏文件或存档。"))
            Text(String(format: L("原引擎：%@"), "\(EngineRegistry.find(folder: expected.gameEngine)?.name ?? expected.gameEngine)"))
                .font(.callout)
            Button(L("选择新目录…")) { chooseFolder() }
                .buttonStyle(.bordered)
            if let candidate {
                Text(candidate.folder).font(.callout).textSelection(.enabled)
                Text(String(format: L("识别引擎：%@"), "\(EngineRegistry.find(folder: candidate.engine)?.name ?? candidate.engine)"))
                    .font(.caption).foregroundStyle(.secondary)
                Toggle(L("我已确认这是同一个游戏，而不只是相同引擎"), isOn: $confirmed)
            }
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            Spacer(minLength: 0)
            HStack {
                Button(L("取消")) { dismiss() }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(L("保存新路径")) {
                    guard let candidate else { return }
                    if store.relocateGame(expected, folder: candidate.folder) { dismiss() }
                    else { error = store.lastAddGameError }
                }
                .buttonStyle(.borderedProminent)
                .disabled(candidate == nil || !confirmed || store.runningGames[expected.id] != nil)
            }
        }
        .padding(24)
        .frame(width: 600, height: 410)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = L("选择移动后的游戏目录")
        panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        confirmed = false; candidate = nil; error = nil
        do {
            let found = try store.inspectGameFolder(url.path)
            guard found.engine == expected.gameEngine else {
                error = L("所选目录的引擎与原记录不同，请重新选择。"); return
            }
            candidate = found
        } catch { self.error = String(format: L("无法使用此目录：%@"), "\(error)") }
    }
}
