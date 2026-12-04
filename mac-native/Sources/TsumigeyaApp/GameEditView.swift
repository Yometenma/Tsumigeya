// 编辑资料弹窗：统一卡片式编辑书架显示名、作品资料与分类归属；
// 引擎类型、启动参数与游戏目录统一收归详情页「启动配置」。
// 全页暂存草稿，点「保存」按本地名称 → 作品资料 → 分类归属顺序落盘，部分失败时更新已完成基线。
import SwiftUI
import TsumigeyaCore

struct GameEditView: View {
    let game: GameRecord
    /// 完成或确认放弃草稿时关闭弹窗。
    var onDone: () -> Void = {}
    @Environment(AppStore.self) private var store: AppStore

    // 暂存草稿（点保存才落盘）。
    @State private var title: String = ""
    @State private var metaDraft: GameDlsiteMeta?
    @State private var metaListText: [String: String] = [:]
    @State private var categoriesDraft: Set<String> = []

    // 基线不能直接读 game：跨文件保存中途失败时需准确记录已落盘部分。
    private struct Snapshot: Equatable {
        var title: String
        var meta: GameDlsiteMeta?
        var categories: Set<String>
    }

    @State private var original: Snapshot?
    @State private var loadedGameID: String?
    @State private var saveError: String?
    @State private var confirmsDiscard = false
    @State private var savedFlash = false
    @State private var savedFlashTask: Task<Void, Never>?

    private var current: Snapshot {
        Snapshot(title: title, meta: metaDraft, categories: categoriesDraft)
    }

    private var isDirty: Bool {
        guard let original else { return false }
        return current != original
    }

    /// 按钮文案：没有未保存改动时是「关闭」，有改动时是「取消」。
    static func dismissTitle(isDirty: Bool) -> String {
        isDirty ? L("取消") : L("关闭")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let saveError {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Text(saveError)
                                .font(.callout)
                                .textSelection(.enabled)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.red.opacity(0.25)))
                    }

                    displayNameCard

                    GameEditMetadataSection(
                        gameId: game.id,
                        dataDir: store.dataDir,
                        metaDraft: $metaDraft,
                        metaListText: $metaListText,
                        baselineMeta: original?.meta
                    )

                    SettingsCard(
                        title: L("分类归属"),
                        subtitle: L("点击勾选或移出分类，刷新资料时不会覆盖"),
                        icon: "tag"
                    ) {
                        GameClassificationEditor(
                            gameID: game.id,
                            draftCategories: $categoriesDraft,
                            onDidRestoreAutomatic: { refreshed in
                                original?.categories = refreshed
                            }
                        )
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)

            Divider()
            footerBar
        }
        .background(Color.tsumigeyaCanvas)
        .interactiveDismissDisabled(isDirty)
        .alert(L("放弃未保存的修改？"), isPresented: $confirmsDiscard) {
            Button(L("放弃修改"), role: .destructive, action: onDone)
            Button(L("继续编辑"), role: .cancel) {}
        } message: {
            Text(L("尚未保存的信息和分类调整会丢失。"))
        }
        .onAppear { loadIfNeeded() }
        .onChange(of: game.id) { _, _ in loadIfNeeded() }
        .onDisappear {
            savedFlashTask?.cancel()
            savedFlashTask = nil
            savedFlash = false
        }
    }

    // MARK: - 顶栏与底栏

    private var headerBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "pencil.and.list.clipboard")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

            VStack(alignment: .leading, spacing: 2) {
                Text(L("编辑资料"))
                    .font(.system(size: 15.5, weight: .bold))
                Text(store.displayTitle(for: game))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 10)

            if isDirty {
                HStack(spacing: 5) {
                    Circle().fill(Color.orange).frame(width: 6, height: 6)
                    Text(L("有未保存的改动"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.12), in: Capsule())
            } else if savedFlash {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                    Text(L("已保存"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.green.opacity(0.12), in: Capsule())
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(Color.tsumigeyaTopBar)
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Button(Self.dismissTitle(isDirty: isDirty)) {
                if isDirty { confirmsDiscard = true }
                else { onDone() }
            }
            .buttonStyle(.bordered)
            .keyboardShortcut(.cancelAction)

            Spacer()

            Button(L("还原")) {
                restore()
            }
            .buttonStyle(.bordered)
            .disabled(!isDirty)

            Button {
                save()
            } label: {
                Text(L("保存"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(isDirty ? Color.tsumigeyaPrimaryLabel : Color.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(
                        isDirty ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(isDirty ? Color.clear : Color.tsumigeyaBorder)
                    )
            }
            .buttonStyle(.plain)
            .keyboardShortcut("s", modifiers: .command)
            .disabled(!isDirty)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - 书架显示名称卡片

    private var displayNameCard: some View {
        SettingsCard(
            title: L("显示名称"),
            subtitle: L("在书架列表与搜索中显示的本地名称"),
            icon: "square.and.pencil"
        ) {
            TextField("", text: $title)
                .formFieldStyle()
        }
    }

    // MARK: - 草稿与保存

    private func loadIfNeeded() {
        guard loadedGameID != game.id else { return }
        original = Snapshot(
            title: game.gameTitle,
            meta: store.meta(for: game.id),
            categories: Set(store.assignments[game.id] ?? [])
        )
        loadedGameID = game.id
        restore()
    }

    private func restore() {
        guard let original else { return }
        title = original.title
        metaDraft = original.meta
        metaListText = [:]
        categoriesDraft = original.categories
        saveError = nil
        savedFlashTask?.cancel()
        savedFlashTask = nil
        savedFlash = false
    }

    private func save() {
        saveError = nil

        if title != original?.title {
            let latest = store.game(id: game.id) ?? game
            guard store.updateGame(
                id: game.id,
                title: title,
                engine: latest.gameEngine,
                gameArgs: latest.gameArgs ?? [:]
            ) else {
                saveError = store.lastAddGameError ?? L("保存失败")
                return
            }
            original?.title = title
        }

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
        flashSaved()
    }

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
