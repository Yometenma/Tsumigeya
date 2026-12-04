// 单页自适应添加游戏面板：支持拖拽文件夹或选择文件/目录，识别引擎后在同页完成确认、命名与缺失运行时就地安装。
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TsumigeyaCore

struct AddGameWizard: View {
    @Environment(AppStore.self) private var store: AppStore

    let initialPath: String?

    private struct ResolvedImport {
        let resolvedFolder: String
        let engine: EngineDefinition?
        let ascendLevel: Int
    }

    @State private var pickedPath: String = ""
    @State private var outcome: ResolvedImport?
    @State private var selectedEngine: String = ""
    @State private var windowsEntry = ""
    @State private var gameTitle: String = ""
    @State private var suggestedTitle: String = ""
    @State private var autoFetchMetadata = true
    @State private var errorMessage: String?
    @State private var isDropTargeted = false

    init(initialPath: String? = nil) {
        self.initialPath = initialPath
    }

    private var runtimeFolder: String {
        store.effectiveRuntimeFolder(for: selectedEngine)
    }

    private var canSave: Bool {
        guard outcome != nil,
              !selectedEngine.isEmpty,
              !gameTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        if selectedEngine == "wine" && windowsEntry.isEmpty { return false }
        return true
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    pickZone
                    if let outcome {
                        detailsSection(outcome)
                    }
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer
        }
        .frame(width: 600, height: 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: \.isFileURL) else { return false }
            inspect(path: url.path)
            return true
        } isTargeted: { targeted in
            withAnimation(.easeInOut(duration: 0.14)) { isDropTargeted = targeted }
        }
        .onAppear {
            if let initialPath, !initialPath.isEmpty, pickedPath.isEmpty {
                inspect(path: initialPath)
            }
        }
    }

    private var header: some View {
        HStack {
            Text(L("添加游戏"))
                .font(.title3.weight(.semibold))
            Spacer()
            Button(L("批量入库…")) {
                store.closeAddGame()
                store.openBatchImport()
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(Color.tsumigeyaLink)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var pickZone: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: pickedPath.isEmpty ? "folder.badge.plus" : "folder.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Color.tsumigeyaAccent)

                VStack(alignment: .leading, spacing: 3) {
                    Text(pickedPath.isEmpty ? L("选择游戏文件夹或里面的任意文件") : L("已选游戏位置"))
                        .font(.subheadline.weight(.semibold))
                    Text(pickedPath.isEmpty
                         ? L("支持直接把解压好的游戏目录拖到这里；选子目录里的文件也会自动向上识别。")
                         : (outcome?.resolvedFolder ?? pickedPath))
                        .font(pickedPath.isEmpty ? .caption : .system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                Spacer(minLength: 8)

                Button {
                    pickFileOrFolder()
                } label: {
                    Label(pickedPath.isEmpty ? L("选择文件或目录…") : L("重新选择…"), systemImage: "folder")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isDropTargeted ? Color.tsumigeyaAccent.opacity(0.12) : Color.tsumigeyaSurface,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Color.tsumigeyaAccent : Color.tsumigeyaBorder,
                    style: StrokeStyle(lineWidth: isDropTargeted ? 1.8 : 1, dash: pickedPath.isEmpty ? [6, 4] : [])
                )
        )
    }

    private func detailsSection(_ outcome: ResolvedImport) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // 识别结论
            if let engine = outcome.engine {
                HStack(spacing: 8) {
                    Label(String(format: L("识别为 %@"), "\(engine.name)"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.subheadline.weight(.semibold))
                    if outcome.ascendLevel > 0 {
                        Text(String(format: L("已自动上溯 %@ 层目录"), "\(outcome.ascendLevel)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Label(L("未自动识别出已知引擎，可在下方手动选择，或确认是否选错目录。"),
                      systemImage: "questionmark.circle.fill")
                    .foregroundStyle(.orange)
                    .font(.callout)
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Text(L("游戏名"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 96, alignment: .leading)
                    TextField(L("游戏名"), text: $gameTitle)
                        .formFieldStyle()
                }

                HStack(spacing: 12) {
                    Text(L("引擎"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 96, alignment: .leading)
                    Picker("", selection: $selectedEngine) {
                        Text(L("请选择引擎")).tag("")
                        ForEach(EngineRegistry.all, id: \.folder) { e in
                            Text(e.launchable ? e.name : String(format: L("%@（仅识别）"), "\(e.name)"))
                                .tag(e.folder)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 260, alignment: .leading)
                    Spacer(minLength: 0)
                }

                if selectedEngine == "wine" {
                    HStack(spacing: 12) {
                        Text(L("Windows 启动文件"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .frame(width: 96, alignment: .leading)
                        Picker("", selection: $windowsEntry) {
                            Text(L("请选择启动文件")).tag("")
                            ForEach(WineRuntime.executables(in: outcome.resolvedFolder), id: \.self) { file in
                                Text((file as NSString).lastPathComponent).tag(file)
                            }
                        }
                        .labelsHidden()
                        Spacer(minLength: 0)
                    }
                    Text(L("请选择游戏本体的 EXE，不要选择安装、卸载或配置程序。首次启动需要初始化独立的 Windows 环境。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

            engineStatusCard
        }
    }

    @ViewBuilder
    private var engineStatusCard: some View {
        let folder = selectedEngine
        let installed = store.isEngineInstalled(folder)
        let progress = store.engineProgress[runtimeFolder]

        if folder.isEmpty {
            EmptyView()
        } else if let e = EngineRegistry.find(folder: folder), !e.launchable {
            Label(L("这个引擎 Tsumigeya 只能识别，不能启动（需要 Windows 兼容层）"),
                  systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
        } else if let progress {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    switch progress {
                    case .step(let label):
                        Text(label).font(.caption).foregroundStyle(.secondary)
                    case .downloading(let name, let received, let total):
                        if let total, total > 0 {
                            Text("\(name)  \(Int(min(1.0, Double(received) / Double(total)) * 100))%")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text(String(format: L("%@  已下载 %@"), "\(name)", "\(ByteFormat.human(received))"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button(L("取消")) { store.cancelEngineInstall(runtimeFolder) }
                        .controlSize(.small)
                }
                ProgressView().progressViewStyle(.linear)
            }
            .padding(12)
            .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8))
        } else if installed {
            Label(L("引擎组件已准备好，保存后即可直接启动"), systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Label(L("这个引擎组件还没准备好"), systemImage: "exclamationmark.circle")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(L("可立刻在此安装，或先保存游戏之后再装。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(String(format: L("安装 %@"), EngineRegistry.find(folder: runtimeFolder)?.name ?? runtimeFolder)) {
                    store.installEngine(runtimeFolder, force: false)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(12)
            .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button(L("取消")) {
                store.closeAddGame()
            }
            .keyboardShortcut(.cancelAction)

            Toggle(L("有唯一编号时自动获取资料"), isOn: $autoFetchMetadata)
                .toggleStyle(.checkbox)
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            Button(L("保存并查找作品")) {
                save(openLookup: true)
            }
            .buttonStyle(.bordered)
            .disabled(!canSave)

            Button(L("保存")) {
                save(openLookup: false)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(!canSave)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - 动作

    private func pickFileOrFolder() {
        errorMessage = nil
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = L("选择游戏文件夹，或目录里的任意一个文件（.app 包也行）")

        guard panel.runModal() == .OK, let url = panel.url else { return }
        inspect(path: url.path)
    }

    private func inspect(path: String) {
        errorMessage = nil
        pickedPath = path
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue,
           let detected = try? store.inspectGameFolder(path) {
            outcome = ResolvedImport(
                resolvedFolder: detected.folder,
                engine: EngineRegistry.find(folder: detected.engine),
                ascendLevel: 0
            )
        } else {
            let found = GameImport.inspect(selectedPath: path)
            outcome = ResolvedImport(
                resolvedFolder: found.resolvedFolder,
                engine: found.engine,
                ascendLevel: found.ascendLevel
            )
        }

        selectedEngine = outcome?.engine?.folder ?? ""
        if WineRuntime.isExecutable(path) {
            windowsEntry = path
        } else if let folder = outcome?.resolvedFolder, WineRuntime.executables(in: folder).count == 1 {
            windowsEntry = WineRuntime.executables(in: folder)[0]
        } else {
            windowsEntry = ""
        }
        suggestedTitle = Self.suggestedTitle(forFolder: outcome?.resolvedFolder ?? path)
        gameTitle = suggestedTitle
    }

    /// 避免把 `GameData`、`www` 这类常见通用子目录名直接当成游戏名。
    static func suggestedTitle(forFolder folder: String) -> String {
        let generic: Set<String> = ["gamedata", "www", "data", "game", "bin", "release", "build"]
        let url = URL(fileURLWithPath: folder)
        let last = url.lastPathComponent
        if generic.contains(last.lowercased()) {
            let parent = url.deletingLastPathComponent().lastPathComponent
            if !parent.isEmpty && parent != "/" { return parent }
        }
        return last
    }

    private func save(openLookup: Bool) {
        errorMessage = nil
        guard let outcome else { return }
        let manuallyEdited = gameTitle.trimmingCharacters(in: .whitespacesAndNewlines) != suggestedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let ok = store.addGame(
            title: gameTitle,
            folder: outcome.resolvedFolder,
            engine: selectedEngine,
            entryPath: windowsEntry,
            titleManuallyEdited: manuallyEdited
        )
        if ok {
            let addedID = store.lastAddedGameID
            store.closeAddGame()
            if openLookup, let addedID {
                store.beginManualRJ(gameId: addedID, autoSearch: true)
            } else if autoFetchMetadata, let addedID, let addedGame = store.game(id: addedID) {
                let codes = store.detectRJ(for: addedGame)
                if codes.count == 1, let code = codes.first {
                    store.fetchMeta(gameId: addedID, rj: code)
                } else if let steamID = DirectWorkReference.detectSteamAppID(inGamePath: addedGame.gamePath) {
                    store.fetchNativeProvider(gameId: addedID, provider: .steam, externalID: steamID, preview: false)
                }
            }
        } else {
            errorMessage = store.lastAddGameError ?? L("保存失败")
        }
    }
}
