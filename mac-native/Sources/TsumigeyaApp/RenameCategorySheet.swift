import SwiftUI
import TsumigeyaCore

struct RenameCategorySheet: View {
    @Environment(AppStore.self) private var store: AppStore
    let categoryID: String
    let currentName: String

    var body: some View {
        CategoryNameSheet(
            title: L("重命名分类"),
            confirmLabel: L("保存"),
            initialName: currentName,
            onCancel: { store.closeRenameCategory() },
            onSubmit: { raw in
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed == currentName {
                    store.closeRenameCategory()
                    return nil
                }
                if let invalid = Categories.validateName(trimmed) {
                    return invalid == .empty
                        ? L("分类名不能为空")
                        : String(format: L("分类名太长了（最多 %@ 个字）"), "\(Categories.nameMax)")
                }
                let others = store.categories.filter { $0.key != categoryID }
                if Categories.isDuplicateName(others, raw: trimmed) {
                    return L("已经有同名分类了")
                }
                if store.renameCategory(id: categoryID, newName: trimmed) {
                    store.closeRenameCategory()
                    return nil
                }
                return store.operationError ?? L("重命名失败")
            }
        )
    }
}
