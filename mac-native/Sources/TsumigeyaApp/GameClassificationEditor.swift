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
        Group {
            Text(L("按已保存的作品类型自动归类；手动勾选或移除在点击「保存」后生效，不受资料刷新影响。题材标签不参与主分类。"))
                .font(.caption)
                .foregroundStyle(.secondary)
            if store.categories.isEmpty {
                Text(L("暂无分类。保存作品资料后可自动归类，也可以在游戏库中新建分类。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Categories.ordered(store.categories), id: \.id) { pair in
                    Toggle(pair.def.sourceWorkType == nil ? pair.def.name : pair.def.name + L("（作品类型）"), isOn: Binding(
                        get: { draftCategories.contains(pair.id) },
                        set: { member in
                            if member { draftCategories.insert(pair.id) }
                            else { draftCategories.remove(pair.id) }
                        }
                    ))
                }
            }
            Button(L("恢复自动分类")) { confirmsRestore = true }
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
                    Text(L("将清除这个游戏的手动分类调整，按已保存的作品类型重新归类。已删除的分类不会恢复。此操作立刻保存。"))
                }
            if let error = store.operationError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }
}
