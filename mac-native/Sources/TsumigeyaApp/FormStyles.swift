// 表单输入控件的统一外观。
import SwiftUI

extension View {
    /// 输入框：圆角边框 + 文字左对齐。
    func formFieldStyle() -> some View {
        textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.leading)
    }
}
