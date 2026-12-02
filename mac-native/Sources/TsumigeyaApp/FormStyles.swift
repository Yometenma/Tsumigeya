// 表单输入控件的统一外观与行对齐。
//
// macOS 26 的 `Form(.grouped)` 不再给 `TextField` 默认边框，行内 `HStack` 还会被当成整体
// 塞到行尾，于是文字贴右、密钥框看起来像一段不可输入的说明文字。`LabeledContent` 才是
// 表单认可的行结构，标签列给固定宽度才能让不同 `Section` 的控件左边界对齐。
import SwiftUI

/// 编辑页与弹窗表单共用的标签列宽度。
let editFormLabelWidth: CGFloat = 132

extension View {
    /// 输入框：圆角边框 + 文字左对齐。
    func formFieldStyle() -> some View {
        textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.leading)
    }

    /// 控件列撑满并左对齐：`Picker` / `Toggle` 在 `LabeledContent` 里默认贴右。
    func formControlAlignment() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 一行表单：左侧固定宽度标签、右侧左对齐控件。
@MainActor
func editFormRow<Content: View>(
    _ label: String, @ViewBuilder content: () -> Content
) -> some View {
    LabeledContent {
        content().formControlAlignment()
    } label: {
        Text(label)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(width: editFormLabelWidth, alignment: .leading)
    }
}

/// 一行表单，标签列宽度交给 `Form` 自适应。
///
/// 带标题的 `TextField("标签", …)` 在 `Form(.grouped)` 里会把输入文字推到右侧；
/// 标签必须移到 `LabeledContent` 的 label 位置，`TextField` 留空标题。
/// 设置页的标签长短差别大（有的一句带括号说明），不适合 `editFormRow` 的定宽标签。
@MainActor
func formRow<Content: View>(
    _ label: String, @ViewBuilder content: () -> Content
) -> some View {
    LabeledContent {
        content().formControlAlignment()
    } label: {
        Text(label)
    }
}
