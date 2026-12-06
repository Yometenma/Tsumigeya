// 跨页面复用的轻量基础组件与文件选择器。
import AppKit
import SwiftUI
import TsumigeyaCore
import UniformTypeIdentifiers

@MainActor
enum FilePickerHelper {
    /// 打开本地图片选择器并返回选中文件 URL。
    static func pickLocalCover() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.message = L("选择一张本地图片作为作品封面（PNG / JPG / WebP / GIF / HEIC）")
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// 分类名称输入弹窗（新建与重命名共用同一表单和校验样式）。
struct CategoryNameSheet: View {
    let title: String
    let confirmLabel: String
    @State private var name: String
    @State private var errorMessage: String?
    @FocusState private var focused: Bool
    let onCancel: () -> Void
    let onSubmit: (String) -> String?

    init(
        title: String,
        confirmLabel: String,
        initialName: String = "",
        onCancel: @escaping () -> Void,
        onSubmit: @escaping (String) -> String?
    ) {
        self.title = title
        self.confirmLabel = confirmLabel
        _name = State(initialValue: initialName)
        self.onCancel = onCancel
        self.onSubmit = onSubmit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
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
                Button(L("取消"), action: onCancel)
                    .keyboardShortcut(.cancelAction)

                Button(confirmLabel) { submit() }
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
        errorMessage = onSubmit(name)
    }
}
