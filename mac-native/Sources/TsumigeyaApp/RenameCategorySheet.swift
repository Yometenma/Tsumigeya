import SwiftUI
import TsumigeyaCore

/// 重命名分类的轻量弹窗，校验规则与新建分类一致，直接复用 `Categories` 纯函数。
struct RenameCategorySheet: View {
    @Environment(AppStore.self) private var store: AppStore
    let categoryID: String
    let currentName: String
    @State private var name: String
    @State private var errorMessage: String?
    @FocusState private var focused: Bool

    init(categoryID: String, currentName: String) {
        self.categoryID = categoryID
        self.currentName = currentName
        _name = State(initialValue: currentName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("重命名分类"))
                .font(.title3.weight(.semibold))

            TextField(L("分类名"), text: $name)
                .formFieldStyle()
                .focused($focused)
                .onSubmit { submit() }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                Text(String(format: L("最多 %@ 个字，不能与已有分类重名。"), "\(Categories.nameMax)"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button(L("取消")) {
                    store.closeRenameCategory()
                }
                .keyboardShortcut(.cancelAction)

                Button(L("保存")) {
                    submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { focused = true }
    }

    private func submit() {
        errorMessage = nil
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == currentName {
            store.closeRenameCategory()
            return
        }
        if let invalid = Categories.validateName(trimmed) {
            errorMessage = invalid == .empty
                ? L("分类名不能为空")
                : String(format: L("分类名太长了（最多 %@ 个字）"), "\(Categories.nameMax)")
            return
        }
        let others = store.categories.filter { $0.key != categoryID }
        if Categories.isDuplicateName(others, raw: trimmed) {
            errorMessage = L("已经有同名分类了")
            return
        }
        if store.renameCategory(id: categoryID, newName: trimmed) {
            store.closeRenameCategory()
        } else {
            errorMessage = store.operationError ?? L("重命名失败")
        }
    }
}
