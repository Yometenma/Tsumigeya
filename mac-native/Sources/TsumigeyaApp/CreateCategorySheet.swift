import SwiftUI
import TsumigeyaCore

struct CreateCategorySheet: View {
    @Environment(AppStore.self) private var store: AppStore

    var body: some View {
        CategoryNameSheet(
            title: L("新建分类"),
            confirmLabel: L("创建"),
            onCancel: { store.closeCreateCategory() },
            onSubmit: { name in
                if let invalid = Categories.validateName(name) {
                    return invalid == .empty
                        ? L("分类名不能为空")
                        : String(format: L("分类名太长了（最多 %@ 个字）"), "\(Categories.nameMax)")
                }
                if Categories.isDuplicateName(store.categories, raw: name) {
                    return L("已经有同名分类了")
                }
                if store.createCategory(name: name) {
                    store.closeCreateCategory()
                    return nil
                }
                return L("创建失败")
            }
        )
    }
}
