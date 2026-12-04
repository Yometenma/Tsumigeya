import AppKit
import SwiftUI
import UniformTypeIdentifiers
import TsumigeyaCore

struct ExternalMetadataView: View {
    @Environment(AppStore.self) private var store: AppStore
    let gameId: String
    @State private var input = ""
    @State private var draft: DlsiteWork?
    @State private var selected: Set<String> = []
    @State private var changed: Set<String> = []
    @State private var syncTitle = true
    @State private var localError: String?
    private var consent: Bool { store.settingBool(.metadataExternalConsent) }
    private var consentBinding: Binding<Bool> {
        Binding(
            get: { store.settingBool(.metadataExternalConsent) },
            set: { store.setSetting(.metadataExternalConsent, .bool($0)) }
        )
    }
    private var busy: Bool { store.fetchingMeta.contains(gameId) }
    private let labels = ["title": L("作品标题"), "titleSub": L("原文／副标题"), "circle": L("开发商／发行商"), "description": L("作品介绍"), "coverUrl": L("封面地址"), "workType": L("作品类型代码"), "ageRating": L("年龄分级"), "releaseDate": L("发售日期"), "series": L("系列"), "tags": L("标签"), "languages": L("游戏支持语言"), "creators": L("制作"), "voiceActors": L("配音"), "supportedSystems": L("原版支持系统")]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let draft {
                preview(draft)
            } else {
                Text(L("输入商店页链接或游戏名由 AI 整理，也可直接手动填写。"))
                    .font(.callout).foregroundStyle(.secondary)
                TextField(L("官网／商店页 HTTPS 链接，或游戏名＋开发商／年份"), text: $input)
                    .textFieldStyle(.roundedBorder).disabled(busy)
                Toggle(L("允许把搜索词发给所选搜索服务、把必要正文发给模型接口（可能收费；状态会自动记住）"), isOn: consentBinding)
                    .font(.caption).disabled(busy)
                HStack {
                    Button(input.lowercased().hasPrefix("https://") ? L("读取并整理页面") : L("联网查找候选")) { start() }
                        .buttonStyle(.borderedProminent).disabled(!consent || busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button(L("手动填写…")) { store.prepareManualExternal(gameId: gameId); loadDraft() }.disabled(busy)
                    if busy { ProgressView().controlSize(.small); Button(L("取消任务")) { store.cancelLookup(gameId: gameId) } }
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(store.externalCandidates[gameId] ?? []) { candidate in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(candidate.title).font(.headline)
                                if !candidate.summary.isEmpty { Text(candidate.summary).font(.caption).lineLimit(4).textSelection(.enabled) }
                                Text(candidate.url).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                HStack {
                                    if let url = MetadataNetwork.publicURL(candidate.url) { Link(L("打开来源核对"), destination: url) }
                                    Button(L("整理此页面并预览")) { store.extractExternal(gameId: gameId, address: candidate.url) }
                                        .disabled(busy || !consent)
                                }
                            }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                Text(L("搜索与模型接口可在「设置 → 作品信息」中配置。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error = localError ?? store.metaError[gameId] {
                Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange).textSelection(.enabled)
            }
        }
        .task(id: gameId) {
            input = store.meta(for: gameId)?.work.pageURL ?? store.game(id: gameId)?.gameTitle ?? ""
            loadDraft()
        }
        .onChange(of: store.metaPreviews[gameId]) { _, _ in loadDraft() }
    }
    private func start() {
        localError = nil
        if input.lowercased().hasPrefix("https://") { store.extractExternal(gameId: gameId, address: input) }
        else { store.searchExternal(gameId: gameId, name: input) }
    }
    private func loadDraft() {
        guard let original = store.metaPreviews[gameId], original.isExternal else { draft = nil; return }
        let old = store.meta(for: gameId)
        let fields = old?.work.identity == original.identity ? Set(old?.editedFields ?? []) : []
        let work = EditedFields.merge(old: old?.work, incoming: original, edited: fields)
        draft = work
        selected = Set(EditedFields.editable.filter { !MetadataFields.text(work, field: $0).isEmpty })
        changed = []; localError = nil
        let isSameWork = old != nil && old?.work.identity == original.identity
        syncTitle = (store.game(id: gameId)?.isTitleManuallyEdited != true) && !isSameWork
    }
    private func preview(_ work: DlsiteWork) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if work.coverUrl != nil {
                        WorkRemoteImage(address: work.coverUrl, external: true, localDataDir: store.dataDir)
                            .frame(height: 150)
                    }
                    Text(L("勾选需要保存的字段，可直接编辑。"))
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(EditedFields.editable, id: \.self) { field in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Toggle(labels[field] ?? field, isOn: Binding(
                                    get: { selected.contains(field) }, set: { if $0 { selected.insert(field) } else { selected.remove(field) } }
                                )).font(.subheadline)
                                if field == "coverUrl" {
                                    Spacer()
                                    Button(L("选择本地图片…")) { pickLocalCoverForDraft() }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                }
                            }
                            if selected.contains(field) {
                                TextField(L("留空表示未知"), text: Binding(
                                    get: { draft.map { MetadataFields.text($0, field: field) } ?? "" },
                                    set: { value in
                                        guard var copy = draft else { return }
                                        MetadataFields.set(&copy, field: field, text: value); draft = copy; changed.insert(field)
                                    }
                                ), axis: .vertical).lineLimit(field == "description" ? 4...12 : 1...3).textFieldStyle(.roundedBorder)
                            }
                            let quotes = work.fieldEvidence.filter { $0.key == field || $0.key.hasPrefix(field + ".") }.sorted { $0.key < $1.key }
                            if !quotes.isEmpty {
                                DisclosureGroup(L("来源引文")) {
                                    ForEach(quotes, id: \.key) { Text($0.value).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                                }
                            }
                        }
                    }
                    if let address = work.pageURL, let url = MetadataNetwork.publicURL(address) {
                        Link(L("来源：") + address, destination: url).font(.caption)
                    }
                    if let old = store.meta(for: gameId), old.work.identity != work.identity {
                        Label(L("确认后将更换当前资料来源，不继承旧作品字段；人工分类与存档不变。"), systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            }
            Toggle(L("同时将游戏库名称更新为作品标题"), isOn: $syncTitle)
                .font(.caption)
            HStack {
                Button(L("返回查找")) { store.discardMetaPreview(gameId: gameId); draft = nil }
                Spacer()
                Button(L("确认保存所选信息")) { save() }.buttonStyle(.borderedProminent)
            }
        }
    }
    private func save() {
        guard let draft else { return }
        let selectedWork = MetadataFields.selecting(draft, existing: store.meta(for: gameId)?.work, fields: selected)
        guard let title = selectedWork.title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            localError = L("请至少填写并保留作品标题。"); return
        }
        if let cover = selectedWork.coverUrl,
           !LocalCoverStore.isLocalCover(cover),
           MetadataNetwork.publicURL(cover) == nil {
            localError = L("封面必须使用公开 HTTPS 图片地址或本地自选图片；不填写时不会生成封面。"); return
        }
        if store.applyExternalPreview(gameId: gameId, work: selectedWork, edited: changed.intersection(selected), syncGameTitle: syncTitle) {
            store.advanceManualRJQueue()
        } else {
            localError = store.metaError[gameId] ?? L("资料未保存，请重新准备预览后再试。")
        }
    }

    private func pickLocalCoverForDraft() {
        localError = nil
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.message = L("选择一张本地图片作为作品封面（PNG / JPG / WebP / GIF / HEIC）")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let localAddress = try LocalCoverStore.save(sourceFileURL: url, dataDir: store.dataDir, gameId: gameId)
            guard var copy = draft else { return }
            copy.coverUrl = localAddress
            draft = copy
            selected.insert("coverUrl")
            changed.insert("coverUrl")
        } catch {
            localError = error.localizedDescription
        }
    }
}
