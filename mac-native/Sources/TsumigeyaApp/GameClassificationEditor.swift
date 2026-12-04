import SwiftUI
import TsumigeyaCore

/// 分类勾选纳入编辑表单的暂存草稿，点「保存」时一并落盘；「恢复自动分类」经二次确认后立即生效。
struct GameClassificationEditor: View {
    let gameID: String
    @Binding var draftCategories: Set<String>
    var onDidRestoreAutomatic: (Set<String>) -> Void = { _ in }
    @Environment(AppStore.self) private var store: AppStore
    @State private var confirmsRestore = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if store.categories.isEmpty {
                Text(L("暂无分类。保存作品资料后可自动归类，也可以在游戏库侧边栏新建分类。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(Categories.ordered(store.categories), id: \.id) { pair in
                        let selected = draftCategories.contains(pair.id)
                        Button {
                            withAnimation(.easeInOut(duration: 0.12)) {
                                if selected { draftCategories.remove(pair.id) }
                                else { draftCategories.insert(pair.id) }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: selected ? "checkmark" : "plus")
                                    .font(.system(size: 10, weight: .bold))
                                Text(pair.def.displayName)
                                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                                if pair.def.sourceWorkType != nil {
                                    Text(L("自动"))
                                        .font(.caption2)
                                        .opacity(0.7)
                                }
                            }
                            .foregroundStyle(selected ? Color.tsumigeyaPrimaryLabel : .primary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                selected ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface,
                                in: Capsule()
                            )
                            .overlay(Capsule().strokeBorder(selected ? Color.clear : Color.tsumigeyaBorder))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button(L("恢复自动分类")) { confirmsRestore = true }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!store.library.manualClassificationGameIDs.contains(gameID))
                .alert(L("恢复自动分类？"), isPresented: $confirmsRestore) {
                    Button(L("恢复自动分类"), role: .destructive) {
                        store.restoreAutomaticClassification(gameId: gameID)
                        let refreshed = Set(store.assignments[gameID] ?? [])
                        draftCategories = refreshed
                        onDidRestoreAutomatic(refreshed)
                    }
                    Button(L("取消"), role: .cancel) {}
                } message: {
                    Text(L("将清除这个游戏的手动分类调整，按作品类型重新归类。"))
                }

            if let error = store.operationError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }
}
