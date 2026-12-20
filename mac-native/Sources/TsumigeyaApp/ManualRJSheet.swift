import SwiftUI
import TsumigeyaCore

struct ManualRJSheet: View {
    @Environment(AppStore.self) private var store: AppStore
    let gameId: String

    @State private var text = ""
    @State private var provider: MetadataProviderKind = .dlsite
    @State private var selectedCategory: String = ""
    @State private var selectedHitID: String?
    @State private var syncTitle = true
    @State private var inputError: String?
    @FocusState private var focused: Bool

    private var busy: Bool {
        store.fetchingMeta.contains(gameId) || store.searchingGameIDs.contains(gameId)
    }

    private var dlsiteHits: [DLsiteSearch.Hit] {
        store.searchHits[gameId] ?? []
    }

    private var nativeHits: [ProviderSearchHit] {
        (store.providerHits[gameId] ?? []).filter { $0.provider == provider }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerBar

            Picker(L("作品信息来源"), selection: $provider) {
                Text("DLsite").tag(MetadataProviderKind.dlsite)
                Text("Steam").tag(MetadataProviderKind.steam)
                Text("VNDB").tag(MetadataProviderKind.vndb)
                Text("itch.io").tag(MetadataProviderKind.itch)
                Text("Bangumi").tag(MetadataProviderKind.bangumi)
                Text(L("AI／手动")).tag(MetadataProviderKind.aiManual)
            }
            .pickerStyle(.segmented)
            .disabled(busy)
            .onChange(of: provider) { _, _ in
                selectedHitID = nil
                inputError = nil
                store.discardMetaPreview(gameId: gameId)
            }

            if provider == .aiManual {
                ExternalMetadataView(gameId: gameId)
            } else {
                unifiedWorkspace
            }
        }
        .padding(20)
        .frame(width: 940, height: 660)
        .background(Color.tsumigeyaCanvas)
        .task(id: gameId) {
            prepareForCurrentGame()
        }
        .onChange(of: store.metaPreviews[gameId]?.identity) { _, _ in
            resetSyncTitleDefault()
        }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(L("查找并关联作品"))
                        .font(.title3.weight(.semibold))
                    if let progress = store.manualRJQueueProgress {
                        Text(String(format: L("队列 %@ / %@"), "\(progress.current)", "\(progress.total)"))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.tsumigeyaSurface, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
                    }
                }
                if let game = store.game(id: gameId) {
                    Text(store.displayTitle(for: game))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            if store.manualRJQueueProgress != nil {
                Button(L("跳过此项")) { store.advanceManualRJQueue() }
                    .disabled(busy)
            }
            Button(L("关闭")) { store.closeManualRJ() }
                .keyboardShortcut(.cancelAction)
        }
    }

    // MARK: - 统一分栏工作区（DLsite / Steam / VNDB / itch.io）

    private var unifiedWorkspace: some View {
        VStack(alignment: .leading, spacing: 12) {
            searchBar

            if let error = inputError ?? store.metaError[gameId] ?? store.searchError[gameId] {
                HStack(spacing: 10) {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .textSelection(.enabled)
                    Spacer()
                    if !busy {
                        Button(L("重试当前查找")) { lookup() }
                            .controlSize(.small)
                    }
                }
            }

            let hasHits = provider == .dlsite ? !dlsiteHits.isEmpty : !nativeHits.isEmpty
            let showSplit = hasHits || store.searchingGameIDs.contains(gameId)
            if showSplit {
                HStack(alignment: .top, spacing: 14) {
                    leftHitsPane
                        .frame(width: 390)
                        .frame(maxHeight: .infinity)
                    Divider()
                    rightPreviewPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if let preview = store.metaPreviews[gameId] {
                previewPaneContent(preview)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.fetchingMeta.contains(gameId) {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(L("正在获取作品详情…"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    L("查找你的作品"),
                    systemImage: "magnifyingglass",
                    description: Text(placeholderDescription)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var searchPlaceholder: String {
        switch provider {
        case .dlsite: return L("作品名 / RJ 或 VJ 编号 / 任意平台作品链接")
        case .steam: return L("游戏名 / Steam 商店链接 / steam:AppID")
        case .vndb: return L("作品名 / VNDB 编号（如 v17）/ VNDB 链接")
        case .itch: return L("游戏名 / itch.io 作品链接（https://作者.itch.io/作品）")
        case .bangumi: return L("作品名 / Bangumi 编号（如 bgm:12345）/ bgm.tv 链接")
        case .aiManual: return ""
        }
    }

    private var placeholderDescription: String {
        switch provider {
        case .dlsite:
            return L("输入作品名、RJ/VJ 编号，或直接粘贴任意支持平台的链接。")
        case .steam:
            return L("输入游戏名、Steam 链接或 AppID。")
        case .vndb:
            return L("输入作品名、v 编号或 VNDB 链接。")
        case .itch:
            return L("输入游戏名或 itch.io 作品链接。")
        case .bangumi:
            return L("输入作品名、bgm:编号 或 bgm.tv 条目链接。")
        case .aiManual:
            return ""
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            TextField(searchPlaceholder, text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { lookup() }
                .disabled(busy)

            if provider == .dlsite {
                Picker(L("分区"), selection: $selectedCategory) {
                    Text(L("全部分区")).tag("")
                    Text(L("成人向")).tag("maniax")
                    Text(L("全年龄")).tag("home")
                    Text(L("商业作品")).tag("pro")
                }
                .labelsHidden()
                .frame(width: 108)
                .disabled(busy)
            }

            if busy {
                Button(L("取消任务")) { store.cancelLookup(gameId: gameId) }
                    .buttonStyle(.bordered)
            } else {
                Button(L("查找")) { lookup() }
                    .buttonStyle(.borderedProminent)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var leftHitsPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.searchingGameIDs.contains(gameId) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("正在搜索…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if provider == .dlsite, let keywords = store.searchKeywordsTried[gameId], !keywords.isEmpty {
                Text(String(format: L("已搜索：%@"), "\(keywords.joined(separator: " → "))"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }
            if provider == .dlsite {
                ForEach(store.searchWarnings[gameId] ?? [], id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            ScrollView {
                if provider == .dlsite, !dlsiteHits.isEmpty {
                    DLsiteSearchResults(
                        hits: dlsiteHits,
                        selectedRJ: selectedHitID ?? store.metaPreviews[gameId]?.rj,
                        onSelect: { rj in
                            selectedHitID = rj
                            store.selectSearchHit(gameId: gameId, rj: rj)
                        },
                        onCancel: {
                            selectedHitID = nil
                            store.clearSearch(gameId: gameId)
                            store.discardMetaPreview(gameId: gameId)
                        }
                    )
                } else if !nativeHits.isEmpty {
                    ProviderSearchResultsView(
                        hits: nativeHits,
                        selectedID: selectedHitID,
                        onSelect: { hit in
                            selectedHitID = hit.id
                            store.fetchNativeProvider(gameId: gameId, provider: hit.provider, externalID: hit.externalID, preview: true)
                        },
                        onCancel: {
                            selectedHitID = nil
                            store.clearSearch(gameId: gameId)
                            store.discardMetaPreview(gameId: gameId)
                        }
                    )
                }
            }
        }
    }

    private var rightPreviewPane: some View {
        Group {
            if store.fetchingMeta.contains(gameId) {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(L("正在获取作品详情…"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let preview = store.metaPreviews[gameId] {
                previewPaneContent(preview)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "doc.text.image")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(L("点击左侧候选查看作品详情并确认关联"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func previewPaneContent(_ work: DlsiteWork) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    WorkRemoteImage(address: work.coverUrl, external: work.isExternal, localDataDir: store.dataDir)
                        .frame(height: 175)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    DLsiteWorkInfo(work: work)
                }
                .padding(.trailing, 4)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                if let workTitle = work.title, !workTitle.isEmpty {
                    Toggle(L("同时将游戏库名称更新为作品标题"), isOn: $syncTitle)
                        .font(.caption)
                }
                if let existing = store.meta(for: gameId), existing.work.identity != work.identity {
                    Label(L("将更换已关联的作品，旧作品的手改信息不会混入新作品；分类与存档不变。"),
                          systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                HStack {
                    if dlsiteHits.isEmpty && nativeHits.isEmpty {
                        Button(L("清除预览")) {
                            selectedHitID = nil
                            store.discardMetaPreview(gameId: gameId)
                        }
                    }
                    Spacer()
                    Button(L("确认关联此作品")) {
                        if store.applyMetaPreview(gameId: gameId, syncGameTitle: syncTitle) {
                            selectedHitID = nil
                            store.advanceManualRJQueue()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
    }

    // MARK: - 状态准备与跨源自动识别

    private func prepareForCurrentGame() {
        inputError = nil
        selectedHitID = nil
        if let existingWork = store.meta(for: gameId)?.work {
            switch existingWork.source {
            case "steam": provider = .steam
            case "vndb": provider = .vndb
            case "itch": provider = .itch
            case "bangumi": provider = .bangumi
            case "external", "manual": provider = .aiManual
            default: provider = .dlsite
            }
        } else if let game = store.game(id: gameId),
                  DirectWorkReference.detectSteamAppID(inGamePath: game.gamePath) != nil,
                  store.detectRJ(for: game).isEmpty {
            provider = .steam
        } else {
            provider = .dlsite
        }

        resetSyncTitleDefault()
        if let game = store.game(id: gameId) {
            if provider == .steam, let appID = store.meta(for: gameId)?.work.externalID ?? DirectWorkReference.detectSteamAppID(inGamePath: game.gamePath) {
                text = "steam:\(appID)"
            } else if provider == .vndb, let vid = store.meta(for: gameId)?.work.externalID {
                text = vid
            } else if provider == .itch, let url = store.meta(for: gameId)?.work.pageURL {
                text = url
            } else {
                text = store.lastKeyword[gameId] ?? store.meta(for: gameId)?.work.rj
                    ?? store.detectRJ(for: game).first ?? DlsiteLookup.searchKeyword(from: game.gameTitle)
                if text.isEmpty { text = DlsiteLookup.fallbackKeyword(fromPath: game.gamePath) }
            }
        } else {
            text = ""
        }
        focused = true
        let shouldAutoSearch = store.consumeManualRJAutoSearch()
        if shouldAutoSearch && provider != .aiManual && !busy
            && store.metaPreviews[gameId] == nil
            && dlsiteHits.isEmpty && nativeHits.isEmpty
            && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lookup()
        }
    }

    private func resetSyncTitleDefault() {
        guard let game = store.game(id: gameId) else { syncTitle = false; return }
        let existing = store.meta(for: gameId)
        let preview = store.metaPreviews[gameId]
        let isSameWork = existing != nil && preview != nil && existing?.work.identity == preview?.identity
        syncTitle = !game.isTitleManuallyEdited && !isSameWork
    }

    private func lookup() {
        guard !busy else { return }
        inputError = nil
        selectedHitID = nil
        store.discardMetaPreview(gameId: gameId)
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }

        // 自动识别任意受支持平台的链接或精确编号，无需手动切页签。
        if let direct = DirectWorkReference.detect(input) {
            switch direct {
            case .dlsite(let rj, let category):
                provider = .dlsite
                let explicitCategory = selectedCategory.isEmpty ? nil : selectedCategory
                store.fetchMeta(gameId: gameId, rj: rj, category: category ?? explicitCategory, preview: true)
            case .steam(let appID):
                provider = .steam
                store.fetchNativeProvider(gameId: gameId, provider: .steam, externalID: appID, preview: true)
            case .vndb(let id):
                provider = .vndb
                store.fetchNativeProvider(gameId: gameId, provider: .vndb, externalID: id, preview: true)
            case .itch(let url):
                provider = .itch
                store.fetchNativeProvider(gameId: gameId, provider: .itch, externalID: url, preview: true)
            case .bangumi(let id):
                provider = .bangumi
                store.fetchNativeProvider(gameId: gameId, provider: .bangumi, externalID: id, preview: true)
            }
            return
        }

        switch provider {
        case .dlsite:
            if input.contains("://") || input.range(of: #"(?i)^[rv]j[-_\s]*\d"#, options: .regularExpression) != nil {
                inputError = L("请输入有效的 RJ / VJ 编号、受支持平台的商品链接，或改用作品名搜索。")
            } else {
                let explicitCategory = selectedCategory.isEmpty ? nil : selectedCategory
                store.searchMeta(gameId: gameId, keyword: input, category: explicitCategory)
            }
        case .steam:
            if input.allSatisfy(\.isNumber), (2...9).contains(input.count) {
                store.fetchNativeProvider(gameId: gameId, provider: .steam, externalID: input, preview: true)
            } else {
                store.searchNativeProvider(gameId: gameId, provider: .steam, keyword: input)
            }
        case .vndb:
            store.searchNativeProvider(gameId: gameId, provider: .vndb, keyword: input)
        case .itch:
            store.searchNativeProvider(gameId: gameId, provider: .itch, keyword: input)
        case .bangumi:
            store.searchNativeProvider(gameId: gameId, provider: .bangumi, keyword: input)
        case .aiManual:
            break
        }
    }
}

/// Steam / VNDB / itch.io 统一搜索结果列表。
private struct ProviderSearchResultsView: View {
    let hits: [ProviderSearchHit]
    let selectedID: String?
    let onSelect: (ProviderSearchHit) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(format: L("找到 %@ 个候选，点击预览后确认"), "\(hits.count)"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("清除结果"), action: onCancel)
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Color.tsumigeyaLink)
            }
            ForEach(hits) { hit in
                ProviderHitCard(hit: hit, isSelected: selectedID == hit.id, onSelect: { onSelect(hit) })
            }
        }
    }
}

private struct ProviderHitCard: View {
    let hit: ProviderSearchHit
    let isSelected: Bool
    let onSelect: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            WorkRemoteImage(address: hit.coverUrl, external: true, maxPixelSize: 240)
                .frame(width: 84, height: 63)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(hit.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle = hit.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let url = URL(string: hit.pageUrl) {
                    Link(L("作品页"), destination: url)
                        .font(.caption2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
        }
        .padding(9)
        .background(
            isSelected
                ? Color.tsumigeyaAccent.opacity(0.14)
                : (isHovered ? Color.tsumigeyaAccent.opacity(0.07) : Color.tsumigeyaSurface),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? Color.tsumigeyaAccent.opacity(0.75)
                        : (isHovered ? Color.tsumigeyaAccent.opacity(0.4) : Color.tsumigeyaBorder),
                    lineWidth: isSelected ? 1.5 : 1
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onTapGesture(perform: onSelect)
        .onHover { isHovered = $0 }
    }
}
