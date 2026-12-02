// 新建分类的小弹窗。用 sheet 而不是行内输入：分类名有校验（非空、不超长、不重名），sheet 有空间
// 把规则写在输入框下面，用户不用试错才知道限制。
// 校验判据全部来自 `Categories`（纯函数，有单测），这里只负责把错误翻成人话。
import SwiftUI
import TsumigeyaCore

struct CreateCategorySheet: View {
    @Environment(AppStore.self) private var store: AppStore
    @State private var name = ""
    @State private var errorMessage: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("新建分类"))
                .font(.title3.weight(.semibold))

            TextField(L("分类名"), text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { create() }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                // 规则写在输入框下面（而不是等用户撞上去才知道）
                Text(String(format: L("最多 %@ 个字，不能与已有分类重名。"), "\(Categories.nameMax)"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button(L("取消")) {
                    store.closeCreateCategory()
                }
                .keyboardShortcut(.cancelAction)

                Button(L("创建")) {
                    create()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear { focused = true }
    }

    private func create() {
        errorMessage = nil

        // 判据不在这里重写：调 `Categories.create`（纯函数，有单测）。返回 nil 时按顺序区分空 / 超长 / 重名，
        // 用户需要知道具体是哪一条。
        if Categories.validateName(name) != nil {
            errorMessage = Categories.validateName(name) == .empty
                ? L("分类名不能为空")
                : String(format: L("分类名太长了（最多 %@ 个字）"), "\(Categories.nameMax)")
            return
        }
        if Categories.isDuplicateName(store.categories, raw: name) {
            errorMessage = L("已经有同名分类了")
            return
        }

        if store.createCategory(name: name) {
            store.closeCreateCategory()
        } else {
            errorMessage = L("创建失败")
        }
    }
}
