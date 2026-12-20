import SwiftUI
import TsumigeyaCore

struct MetadataLookupSheet: View {
    @Bindable var store: IOSAppStore
    let game: GameRecord
    @Environment(\.dismiss) private var dismiss

    @State private var directInput = ""
    @State private var searchKeyword: String
    @State private var provider: MetadataProviderKind = .dlsite
    @State private var hits: [ProviderSearchHit] = []
    @State private var isBusy = false
    @State private var errorMessage: String?

    init(store: IOSAppStore, game: GameRecord) {
        self.store = store
        self.game = game
        _searchKeyword = State(initialValue: game.gameTitle)
    }

    var body: some View {
        NavigationStack {
            List {
                Section(L("按编号或链接直接抓取")) {
                    HStack {
                        TextField(L("RJ 号 / Steam / VNDB / itch 链接"), text: $directInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button(L("抓取")) {
                            Task { await runDirectFetch() }
                        }
                        .disabled(isBusy || directInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section(L("关键词检索（需手动确认结果）")) {
                    Picker(L("数据源"), selection: $provider) {
                        Text("DLsite").tag(MetadataProviderKind.dlsite)
                        Text("Steam").tag(MetadataProviderKind.steam)
                        Text("VNDB").tag(MetadataProviderKind.vndb)
                        Text("itch.io").tag(MetadataProviderKind.itch)
                        Text("Bangumi").tag(MetadataProviderKind.bangumi)
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        TextField(L("输入作品名或关键词"), text: $searchKeyword)
                            .onSubmit { Task { await runSearch() } }
                        Button(L("搜索")) {
                            Task { await runSearch() }
                        }
                        .disabled(isBusy || searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                if isBusy {
                    Section {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }
                }

                if !hits.isEmpty {
                    Section(L("候选作品（%lld）", hits.count)) {
                        ForEach(hits) { hit in
                            Button {
                                Task { await applyHit(hit) }
                            } label: {
                                HStack(spacing: 12) {
                                    CoverArtworkView(coverURL: hit.coverUrl, dataDir: store.dataDir)
                                        .frame(width: 68, height: 51)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(hit.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                        if let subtitle = hit.subtitle, !subtitle.isEmpty {
                                            Text(subtitle)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Text(hit.externalID)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                            .disabled(isBusy)
                        }
                    }
                }
            }
            .navigationTitle(L("作品元数据"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("关闭")) { dismiss() }
                }
            }
        }
    }

    private func runDirectFetch() async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let work = try await store.fetchDirectWork(input: directInput)
            await store.saveMetadata(work, for: game)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runSearch() async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            hits = try await store.searchMetadata(provider: provider, keyword: searchKeyword)
            if hits.isEmpty {
                errorMessage = L("未搜索到匹配作品，可尝试简化关键词或粘贴作品链接。")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func applyHit(_ hit: ProviderSearchHit) async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let work = try await store.fetchProviderHit(hit)
            await store.saveMetadata(work, for: game)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
