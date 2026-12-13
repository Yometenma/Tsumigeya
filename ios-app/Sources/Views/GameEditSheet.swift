import SwiftUI
import TsumigeyaCore

struct GameEditSheet: View {
    @Bindable var store: IOSAppStore
    let game: GameRecord
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var engine: String
    @State private var circle: String
    @State private var descriptionText: String
    @State private var tagsText: String

    init(store: IOSAppStore, game: GameRecord) {
        self.store = store
        self.game = game
        let work = store.metadata(for: game.id)?.work
        _title = State(initialValue: game.gameTitle)
        _engine = State(initialValue: game.gameEngine)
        _circle = State(initialValue: work?.circle ?? "")
        _descriptionText = State(initialValue: work?.description ?? "")
        _tagsText = State(initialValue: (work?.tags ?? []).joined(separator: ", "))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L("基本信息")) {
                    TextField(L("作品标题"), text: $title)
                    Picker(L("识别引擎"), selection: $engine) {
                        ForEach(EngineRegistry.all, id: \.folder) { item in
                            Text(item.name).tag(item.folder)
                        }
                    }
                }

                Section(L("作品资料（手动编辑项不会被刷新覆盖）")) {
                    TextField(L("社团 / 制作组"), text: $circle)
                    TextField(L("标签（逗号分隔）"), text: $tagsText)
                    TextEditor(text: $descriptionText)
                        .frame(minHeight: 100)
                }
            }
            .navigationTitle(L("编辑作品"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("保存")) {
                        Task {
                            await store.updateGame(
                                id: game.id,
                                title: title,
                                engine: engine,
                                gameArgs: game.gameArgs ?? [:])

                            var work = store.metadata(for: game.id)?.work
                                ?? DlsiteWork(rj: "", title: title, fetchedAt: PlayStatsStore.isoString(from: Date()))
                            var edited = Set(store.metadata(for: game.id)?.editedFields ?? [])
                            work.title = title
                            work.circle = circle.isEmpty ? nil : circle
                            work.description = descriptionText.isEmpty ? nil : descriptionText
                            work.tags = tagsText
                                .split(separator: ",")
                                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                                .filter { !$0.isEmpty }
                            edited.formUnion(["title", "circle", "description", "tags"])
                            let currentGame = store.game(id: game.id) ?? game
                            await store.saveMetadata(work, for: currentGame, editedFields: Array(edited).sorted())
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}
