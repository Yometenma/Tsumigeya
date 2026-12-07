import SwiftUI
import TsumigeyaCore

struct AssistanceSheet: View {
    @Bindable var store: IOSAppStore
    let game: GameRecord
    @Environment(\.dismiss) private var dismiss

    @State private var project: AssistanceProject?
    @State private var options = AssistanceOptions()
    @State private var isInstalled = false
    @State private var isBusy = false
    @State private var infoMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                if let project {
                    Section(L("引擎与模块")) {
                        LabeledContent(L("识别引擎"), value: project.displayName)
                        LabeledContent(L("当前状态"), value: isInstalled ? L("已注入") : L("未注入"))
                    }

                    Section(L("功能开关")) {
                        Toggle(L("启用游戏内翻译"), isOn: $options.translation)
                        Toggle(L("启用游戏内修改器面板"), isOn: $options.cheats)
                    }

                    Section(L("译文排版")) {
                        Picker(L("显示模式"), selection: $options.displayMode) {
                            Text(L("仅译文")).tag("translated")
                            Text(L("双语对照")).tag("bilingual")
                            Text(L("仅原文")).tag("original")
                        }
                        Toggle(L("对话框自动换行"), isOn: $options.wordWrap)
                        HStack {
                            Text(L("字号比例"))
                            Spacer()
                            Text(String(format: "%.0f%%", options.fontScale * 100))
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $options.fontScale, in: 0.75...1.0, step: 0.02)
                    }

                    Section {
                        Button {
                            Task { await apply() }
                        } label: {
                            Label(L("应用到游戏"), systemImage: "checkmark.circle.fill")
                        }
                        .disabled(isBusy)

                        if isInstalled {
                            Button(role: .destructive) {
                                Task { await remove() }
                            } label: {
                                Label(L("移除辅助并恢复原页面"), systemImage: "arrow.uturn.backward")
                            }
                            .disabled(isBusy)
                        }
                    }

                    if let errorMessage {
                        Section { Text(errorMessage).font(.footnote).foregroundStyle(.red) }
                    } else if let infoMessage {
                        Section { Text(infoMessage).font(.footnote).foregroundStyle(.secondary) }
                    }

                    Section(L("使用说明")) {
                        Text(project.module.cheatInstructions)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        Text(L("当前作品未识别为支持游戏内辅助注入的引擎（目前支持 RPG Maker MV/MZ 与 TyranoScript）。"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(L("翻译与修改器"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭")) { dismiss() }
                }
            }
            .onAppear { loadState() }
        }
    }

    private func loadState() {
        project = store.detectAssistanceProject(for: game)
        if let existing = store.currentAssistanceOptions(for: game) {
            options = existing
            isInstalled = true
        } else {
            options = AssistanceOptions(translation: false, cheats: true)
            isInstalled = false
        }
    }

    private func apply() async {
        isBusy = true
        errorMessage = nil
        infoMessage = nil
        defer { isBusy = false }
        do {
            try await store.applyAssistance(options: options, for: game)
            isInstalled = true
            infoMessage = L("配置已写入，启动游戏即可生效（iOS 支持运行期自动捕获并实时翻译未译台词）。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func remove() async {
        isBusy = true
        errorMessage = nil
        infoMessage = nil
        defer { isBusy = false }
        do {
            try await store.removeAssistance(for: game)
            isInstalled = false
            infoMessage = L("已恢复原始页面。")
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
