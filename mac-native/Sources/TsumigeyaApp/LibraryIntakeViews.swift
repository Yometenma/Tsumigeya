// 批量入库与重新定位目录弹窗：统一卡片式引导布局，
// 降低路径与扫描信息的视觉噪音，同时严格保留勾选确认、冲突拦截与引擎匹配校验。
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
    @State private var summary = L("选择存放多个游戏的文件夹，扫描后勾选要加入的作品。")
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
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            Divider()

            VStack(alignment: .leading, spacing: 12) {
                if !warnings.isEmpty {
                    DisclosureGroup(String(format: L("有 %@ 处目录无法读取"), "\(warnings.count)")) {
                        ScrollView {
                            Text(warnings.joined(separator: "\n"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(maxHeight: 72)
                        .padding(.top, 6)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .padding(10)
                    .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.orange.opacity(0.22)))
                }

                if let error {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(error)
                            .font(.callout)
                            .textSelection(.enabled)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.red.opacity(0.25)))
                }

                if scanToken != nil {
                    scanningPlaceholder
                } else if candidates.isEmpty {
                    emptyGuideCard
                } else {
                    selectionToolbar
                    candidateScrollList
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()
            footerBar
        }
        .frame(width: 780, height: 590)
        .background(Color.tsumigeyaCanvas)
        .onAppear {
            if !didAutoScan, let folder = initialRootFolder, !folder.isEmpty {
                didAutoScan = true
                store.pendingBatchScanFolder = nil
                startScan(folder: folder)
            }
        }
        .onDisappear { scanTask?.cancel() }
    }

    // MARK: - 顶栏与底栏

    private var headerBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

            VStack(alignment: .leading, spacing: 2) {
                Text(L("批量入库"))
                    .font(.system(size: 15.5, weight: .bold))
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 10)

            if scanToken != nil {
                Button(L("取消扫描")) { cancelScan() }
                    .buttonStyle(.bordered)
            } else {
                Button {
                    chooseRoot()
                } label: {
                    Label(candidates.isEmpty ? L("选择目录并扫描…") : L("重新选择目录…"), systemImage: "folder")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(Color.tsumigeyaTopBar)
    }

    private var footerBar: some View {
        let canAdd = !selected.isEmpty && scanToken == nil
        return HStack(spacing: 10) {
            Button(L("取消")) {
                cancelScan()
                dismiss()
            }
            .buttonStyle(.bordered)
            .keyboardShortcut(.cancelAction)

            Spacer()

            Text(L("仅加入游戏库清单，不会移动文件或自动联网。"))
                .font(.caption)
                .foregroundStyle(.secondary)

            Button {
                let chosen = candidates.filter { selected.contains($0.id) }
                if store.addBatch(chosen) { dismiss() }
                else { error = store.lastAddGameError }
            } label: {
                Text(String(format: L("添加所选（%@）"), "\(selected.count)"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(canAdd ? Color.tsumigeyaPrimaryLabel : Color.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(
                        canAdd ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(canAdd ? Color.clear : Color.tsumigeyaBorder)
                    )
            }
            .buttonStyle(.plain)
            .disabled(!canAdd)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - 主体状态

    private var emptyGuideCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.stack.3d.down.right")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(.secondary)

            VStack(spacing: 5) {
                Text(L("选择一个存放多个游戏的文件夹"))
                    .font(.system(size: 15, weight: .semibold))
                Text(L("启动器会自动向下扫描最多三层目录，识别各引擎作品后由你勾选确认入库。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }

            Button {
                chooseRoot()
            } label: {
                Label(L("选择目录并扫描…"), systemImage: "folder.badge.plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.tsumigeyaPrimaryLabel)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.tsumigeyaPrimaryFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)

            Text(L("最多扫描 2000 个目录、200 个候选；个别未识别到的作品可使用单个添加。"))
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private var scanningPlaceholder: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(L("正在扫描游戏目录…"))
                .font(.callout.weight(.medium))
            Text(L("识别游戏引擎结构不会修改任何文件，可随时取消。"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private var selectionToolbar: some View {
        HStack(spacing: 8) {
            Button(L("全选可用项")) {
                selected = Set(selectableIDs)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(selectableIDs.isEmpty)

            Button(L("取消全选")) {
                selected.removeAll()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(selected.isEmpty)

            Text(String(format: L("可选 %lld / 共 %lld 项"), Int64(selectableIDs.count), Int64(candidates.count)))
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            Spacer()

            Toggle(L("隐藏已入库项"), isOn: $hideExisting)
                .toggleStyle(.checkbox)
                .font(.caption)
        }
    }

    private var candidateScrollList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if visibleCandidates.isEmpty {
                    Text(L("当前筛选下没有可显示的游戏，可取消「隐藏已入库项」查看全部。"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                } else {
                    ForEach(visibleCandidates) { $candidate in
                        candidateRow($candidate)
                    }
                }
            }
            .padding(.bottom, 4)
        }
    }

    private func candidateRow(_ candidate: Binding<LibraryIntake.Candidate>) -> some View {
        let value = candidate.wrappedValue
        let conflict = store.intakeConflict(value)
        let definition = EngineRegistry.find(folder: value.engine)
        let installed = store.isEngineInstalled(value.engine)
        let isChecked = selected.contains(value.id)

        return HStack(alignment: .top, spacing: 12) {
            Toggle(L("选择游戏"), isOn: Binding(
                get: { isChecked },
                set: { if $0 { selected.insert(value.id) } else { selected.remove(value.id) } }
            ))
            .labelsHidden()
            .toggleStyle(.checkbox)
            .disabled(conflict != nil || scanToken != nil)
            .padding(.top, 4)

            VStack(alignment: .leading, spacing: 6) {
                TextField(L("游戏名"), text: candidate.title)
                    .formFieldStyle()
                    .disabled(scanToken != nil || conflict != nil)

                Text((value.folder as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(value.folder)

                if value.engine == "wine" {
                    HStack(spacing: 8) {
                        Text(L("启动程序"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker(L("Windows 启动文件"), selection: candidate.entryPath) {
                            Text(L("请选择启动文件")).tag("")
                            ForEach(WineRuntime.executables(in: value.folder), id: \.self) { file in
                                Text((file as NSString).lastPathComponent).tag(file)
                            }
                        }
                        .labelsHidden()
                        .disabled(scanToken != nil || conflict != nil)
                    }
                }

                if let conflict {
                    Label(conflict, systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            VStack(alignment: .trailing, spacing: 5) {
                Text(definition?.name ?? value.engine)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.tsumigeyaSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))

                HStack(spacing: 4) {
                    Circle()
                        .fill(definition?.launchable == false ? Color.gray : (installed ? Color.green : Color.tsumigeyaCaution))
                        .frame(width: 5.5, height: 5.5)
                    Text(definition?.launchable == false ? L("仅识别") :
                         (installed ? L("引擎已就绪") : L("入库后可一键安装")))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minWidth: 120, alignment: .trailing)
        }
        .padding(12)
        .background(
            isChecked ? Color.tsumigeyaCard : Color.tsumigeyaCard.opacity(conflict == nil ? 1 : 0.65),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isChecked ? Color.tsumigeyaAccent.opacity(0.4) : Color.tsumigeyaBorder, lineWidth: 1)
        )
    }

    // MARK: - 扫描动作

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
        selected.removeAll()
        candidates.removeAll()
        warnings.removeAll()
        error = nil
        let token = UUID()
        scanToken = token
        summary = L("正在扫描…")
        scanTask = Task { @MainActor in
            do {
                let result = try await store.scanGames(folder: folder)
                guard !Task.isCancelled, scanToken == token else { return }
                candidates = result.candidates
                warnings = result.warnings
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
            scanToken = nil
            scanTask = nil
        }
    }

    private func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        scanToken = nil
        summary = L("扫描已取消，未添加任何游戏。")
    }
}

// MARK: - 重新定位游戏目录弹窗

struct RelocateGameView: View {
    @Environment(AppStore.self) private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var expected: GameRecord
    @State private var candidate: LibraryIntake.Candidate?
    @State private var confirmed = false
    @State private var error: String?

    init(game: GameRecord) { _expected = State(initialValue: game) }

    private var engineName: String {
        EngineRegistry.find(folder: expected.gameEngine)?.name ?? expected.gameEngine
    }

    var body: some View {
        let canSave = candidate != nil && confirmed && store.runningGames[expected.id] == nil

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "folder.badge.questionmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
                    .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

                VStack(alignment: .leading, spacing: 2) {
                    Text(L("重新定位游戏目录"))
                        .font(.system(size: 15, weight: .bold))
                    Text(L("只更新文件夹位置，保留作品资料、分类、游玩时长与启动设置。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(Color.tsumigeyaTopBar)

            Divider()

            VStack(alignment: .leading, spacing: 14) {
                // 当前游戏信息卡
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(expected.gameTitle)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        Spacer()
                        Text(engineName)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.tsumigeyaSurface, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
                    }
                    Text((DetectPath.gameDirForFiles(expected.gamePath) as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))

                // 选择新目录卡片
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("新的游戏目录"))
                                .font(.system(size: 13, weight: .semibold))
                            Text(L("请选择移动后的同一游戏文件夹（不会移动任何文件或存档）。"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(candidate == nil ? L("选择新目录…") : L("重新选择…")) {
                            chooseFolder()
                        }
                        .buttonStyle(.bordered)
                    }

                    if let candidate {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                Text(String(format: L("引擎匹配：%@"), EngineRegistry.find(folder: candidate.engine)?.name ?? candidate.engine))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.green)
                            }
                            Text((candidate.folder as NSString).abbreviatingWithTildeInPath)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .lineLimit(2)
                            Toggle(L("我已确认这是同一个游戏，而不只是相同引擎"), isOn: $confirmed)
                                .toggleStyle(.checkbox)
                                .font(.callout)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
                    }

                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .textSelection(.enabled)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))

                Spacer(minLength: 0)
            }
            .padding(20)

            Divider()

            HStack {
                Button(L("取消")) { dismiss() }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button {
                    guard let candidate else { return }
                    if store.relocateGame(expected, folder: candidate.folder) { dismiss() }
                    else { error = store.lastAddGameError }
                } label: {
                    Text(L("保存新路径"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(canSave ? Color.tsumigeyaPrimaryLabel : Color.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            canSave ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(canSave ? Color.clear : Color.tsumigeyaBorder)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canSave)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 600, height: 410)
        .background(Color.tsumigeyaCanvas)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = L("选择移动后的游戏目录")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        confirmed = false
        candidate = nil
        error = nil
        do {
            let found = try store.inspectGameFolder(url.path)
            guard found.engine == expected.gameEngine else {
                error = L("所选目录的引擎与原记录不同，请重新选择。")
                return
            }
            candidate = found
        } catch {
            self.error = String(format: L("无法使用此目录：%@"), "\(error)")
        }
    }
}
