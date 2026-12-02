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
//
// 拆分（纯搬运，行为不变）：
//   · 引擎参数表单与 `EngineArgRow` → `EngineArgFormView.swift`
//   · 作品信息草稿字段 → `GameEditMetadataSection.swift`
//   · 可折叠区块的标题行 → 本文件末尾的 `editSectionHeader`
//   本文件只剩页面骨架与合并保存（Snapshot / 草稿 / 保存）。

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
            editSectionHeader(L("本地信息"), L("游戏名、引擎、路径"), isOpen: $localOpen)
        }
    }

    // MARK: - DLsite 元数据编辑

    /// 元数据编辑区块交给 `GameEditMetadataSection`：
    /// ⚠️ 草稿基线（`original?.meta`）必须一起传下去，手改标记要拿它比对。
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
            if categoriesOpen { GameClassificationEditor(gameID: game.id) }
        } header: {
            editSectionHeader(L("分类"), L("自动归类，手动调整立刻保存"), isOpen: $categoriesOpen)
        }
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

// MARK: - 区块标题（可折叠）

/// 折叠区块的标题行：图标随展开状态变化，整行可点。
///
/// ⚠️ 只切换 `isOpen`，内容显隐由各区块自己按同一个值判断 ——
///    早期只改图标不改内容，那是假折叠（见 `localSection` 的注释）。
///
/// 独立成自由函数（原来是 `GameEditView` 的私有方法）是为了让拆出去的区块共用；
/// `@MainActor` 与视图主体保持同一隔离域，否则 `.buttonStyle(.plain)` 不可达。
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
