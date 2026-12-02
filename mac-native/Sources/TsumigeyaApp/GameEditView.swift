// 编辑页：改一个游戏的本地信息、引擎参数、作品信息与分类归属。全页统一暂存草稿，点「保存」时一并落盘；
// 跨文件提交按本地信息 → 作品信息 → 分类归属顺序执行，任一步失败都会更新已完成部分的基线并保留未提交草稿供重试。
//
// 页面骨架与合并保存在这里；引擎参数表单在 `EngineArgFormView.swift`，作品信息草稿在
// `GameEditMetadataSection.swift`，可折叠区块的标题行是文件末尾的 `editSectionHeader`。

import SwiftUI
import TsumigeyaCore

struct GameEditView: View {
    let game: GameRecord
    /// 完成或确认放弃草稿时关闭编辑表单。
    var onDone: () -> Void = {}
    @Environment(AppStore.self) private var store: AppStore

    // 展开状态。默认只展开「本地信息」与「引擎参数」（改得最多），分类与诊断默认收起。
    @State private var localOpen = true
    @State private var argsOpen = true
    @State private var categoriesOpen = false
    /// 元数据区块默认展开：收起时用户看不到这个功能存在。有元数据时它是「你要改的东西」，
    /// 没有时只显示一行提示，两种状态都不占地方。
    @State private var metaOpen = true

    // 暂存的编辑值（点保存才落盘）。
    @State private var title: String = ""
    @State private var engine: String = ""
    @State private var gameArgs: [String: JSONValue] = [:]
    @State private var metaDraft: GameDlsiteMeta?
    @State private var metaListText: [String: String] = [:]
    @State private var argsByEngine: [String: [String: JSONValue]] = [:]
    @State private var categoriesDraft: Set<String> = []

    // 基线不能直接读 game：第一步保存会发布新的 game，第二步仍可能失败。
    private struct Snapshot: Equatable {
        var title: String
        var engine: String
        var gameArgs: [String: JSONValue]
        var meta: GameDlsiteMeta?
        var categories: Set<String>
    }

    @State private var original: Snapshot?
    @State private var loadedGameID: String?
    @State private var saveError: String?
    @State private var confirmsDiscard = false
    /// 保存成功后的短暂反馈；保存本身不改 `isDirty` 的判据（它始终由草稿与基线比较得出）。
    @State private var savedFlash = false
    @State private var savedFlashTask: Task<Void, Never>?

    private var current: Snapshot {
        Snapshot(title: title, engine: engine, gameArgs: gameArgs, meta: metaDraft, categories: categoriesDraft)
    }

    private var isDirty: Bool {
        guard let original else { return false }
        return current != original
    }

    /// 左上角按钮文案：没有未保存改动时是「关闭」，有改动时是「取消」。
    /// 两件事的心智不同 —— 没改却写「完成」会让人以为有东西要提交，改了点「完成」又弹出放弃警告更割裂。
    static func dismissTitle(isDirty: Bool) -> String {
        isDirty ? L("取消") : L("关闭")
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
            // 必须给背景色，否则 Form 的内容会透上来与 header 重叠。
            .background(.bar)
        }
        .interactiveDismissDisabled(isDirty)
        .alert(L("放弃未保存的修改？"), isPresented: $confirmsDiscard) {
            Button(L("放弃修改"), role: .destructive, action: onDone)
            Button(L("继续编辑"), role: .cancel) {}
        } message: {
            Text(L("尚未保存的信息和分类调整会丢失。"))
        }
        .onAppear {
            loadIfNeeded()
        }
        .onChange(of: game.id) { _, _ in
            loadIfNeeded()
        }
        .onDisappear {
            // 视图走了还留着定时器，回来时会闪一个早已过期的「已保存」。
            savedFlashTask?.cancel()
            savedFlashTask = nil
            savedFlash = false
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                if isDirty { confirmsDiscard = true }
                else { onDone() }
            } label: {
                Text(Self.dismissTitle(isDirty: isDirty))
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
            } else if savedFlash {
                Label(L("已保存"), systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .transition(.opacity)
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
            // 必须按 `localOpen` 显隐内容。只把 `isOpen` 传给 `headerRow` 换图标时，图标变了、内容却一直显示 ——
            // 那不是折叠，是假折叠按钮，静态截图还看不出来。
            if localOpen {
            editFormRow(L("游戏名")) {
                TextField("", text: $title)
                    .formFieldStyle()
            }

            editFormRow(L("引擎")) {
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

            editFormRow(L("路径")) {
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
            editSectionHeader(L("本地信息"), L("游戏名、引擎、路径"), isOpen: $localOpen)
        }
    }

    // MARK: - DLsite 元数据编辑

    /// 元数据编辑区块交给 `GameEditMetadataSection`：草稿基线（`original?.meta`）要一起传下去，手改标记靠它比对。
    private var metaSection: some View {
        GameEditMetadataSection(
            metaDraft: $metaDraft,
            metaListText: $metaListText,
            baselineMeta: original?.meta,
            isOpen: $metaOpen)
    }

    // MARK: - 引擎参数

    /// 参数表单交给 `EngineArgFormSection`：只传草稿与展开状态，不碰保存逻辑。
    private var argsSection: some View {
        EngineArgFormSection(
            game: game,
            engine: engine,
            gameArgs: $gameArgs,
            saveError: $saveError,
            isOpen: $argsOpen)
    }

    // MARK: - 分类

    private var categoriesSection: some View {
        Section {
            if categoriesOpen {
                GameClassificationEditor(
                    gameID: game.id,
                    draftCategories: $categoriesDraft,
                    onDidRestoreAutomatic: { refreshed in
                        original?.categories = refreshed
                    }
                )
            }
        } header: {
            editSectionHeader(L("分类"), L("手动调整将随本次保存一并生效"), isOpen: $categoriesOpen)
        }
    }

    // MARK: - 草稿与保存

    private func loadIfNeeded() {
        // onAppear 可能再次触发，不能把保存失败后仍在编辑的草稿覆盖掉。
        guard loadedGameID != game.id else { return }
        original = Snapshot(
            title: game.gameTitle, engine: game.gameEngine,
            gameArgs: game.gameArgs ?? [:], meta: store.meta(for: game.id),
            categories: Set(store.assignments[game.id] ?? []))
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
        categoriesDraft = original.categories
        saveError = nil
        // 还原的语义是「回到基线」，此时不该再挂着上一次保存留下的提示。
        savedFlashTask?.cancel()
        savedFlashTask = nil
        savedFlash = false
    }

    private func switchEngine(to newEngine: String) {
        guard newEngine != engine else { return }
        argsByEngine[engine] = gameArgs
        engine = newEngine
        // 参数键可能同名但语义不同，首次切换不能继承旧引擎的覆盖值。
        gameArgs = argsByEngine[newEngine] ?? [:]
    }

    private func save() {
        saveError = nil
        guard store.updateGame(
            id: game.id, title: title, engine: engine, gameArgs: gameArgs)
        else {
            saveError = store.lastAddGameError ?? L("保存失败")
            return
        }

        // 本地记录已落盘；若后续步骤失败，还原必须反映实际已保存的范围。
        original?.title = title
        original?.engine = engine
        original?.gameArgs = gameArgs
        if let meta = metaDraft, meta != original?.meta {
            guard store.updateMeta(gameId: game.id, meta: meta) else {
                saveError = String(format: L("本地信息已保存；%@"), "\(store.lastAddGameError ?? "保存作品信息失败")")
                return
            }
            original?.meta = meta
        }
        let baselineCategories = original?.categories ?? Set(store.assignments[game.id] ?? [])
        if categoriesDraft != baselineCategories {
            let added = categoriesDraft.subtracting(baselineCategories).sorted()
            let removed = baselineCategories.subtracting(categoriesDraft).sorted()
            for id in added {
                store.setCategoryMembership(gameId: game.id, categoryId: id, member: true, silent: true)
                if let err = store.operationError {
                    original?.categories = Set(store.assignments[game.id] ?? [])
                    saveError = String(format: L("本地信息已保存；分类保存未完成：%@"), err)
                    return
                }
            }
            for id in removed {
                store.setCategoryMembership(gameId: game.id, categoryId: id, member: false, silent: true)
                if let err = store.operationError {
                    original?.categories = Set(store.assignments[game.id] ?? [])
                    saveError = String(format: L("本地信息已保存；分类保存未完成：%@"), err)
                    return
                }
            }
            original?.categories = Set(store.assignments[game.id] ?? [])
            categoriesDraft = original?.categories ?? categoriesDraft
        }
        original = current
        argsByEngine[engine] = gameArgs
        flashSaved()
    }

    /// 保存成功后的短暂「已保存」提示：绿色对勾比「按钮变灰」更能说明写盘真的发生了。
    private func flashSaved() {
        savedFlashTask?.cancel()
        withAnimation(.easeInOut(duration: 0.15)) { savedFlash = true }
        savedFlashTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.15)) { savedFlash = false }
        }
    }
}

// MARK: - 区块标题（可折叠）

/// 折叠区块的标题行：图标随展开状态变化，整行可点。只切换 `isOpen`，内容显隐由各区块自己按同一个值判断。
/// 独立成自由函数是为了让拆出去的区块共用；`@MainActor` 与视图主体同一隔离域，否则 `.buttonStyle(.plain)` 不可达。
@MainActor
func editSectionHeader(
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
