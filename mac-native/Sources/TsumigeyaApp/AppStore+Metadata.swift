import Foundation
import TsumigeyaCore

// 保留统一界面入口，但不重复持有资料和队列的状态。
extension AppStore {
    var metadataAPISettings: MetadataAPISettings {
        var result = MetadataAPISettings()
        result.endpoint = settingString(.metadataEndpoint).trimmingCharacters(in: .whitespacesAndNewlines)
        result.model = settingString(.metadataModel)
        result.mode = MetadataAPISettings.Mode(rawValue: settingString(.metadataMode)) ?? .chat
        result.authorizedLANEndpoint = settingString(.metadataLANEndpoint)
        result.timeoutSeconds = Double(settingString(.metadataTimeout)) ?? 180
        result.inputCharacters = Int(settingString(.metadataInputLimit)) ?? 16_000
        result.jsonOutput = settingBool(.metadataJSONOutput)
        result.disableThinking = settingBool(.metadataDisableThinking)
        return result
    }
    var metadataSearchSettings: MetadataSearchSettings {
        var result = MetadataSearchSettings()
        result.provider = MetadataSearchSettings.Provider(rawValue: settingString(.metadataSearchProvider)) ?? .native
        result.endpoint = settingString(.metadataSearchEndpoint)
        result.authorizedLANEndpoint = settingString(.metadataSearchLANEndpoint)
        result.limit = Int(settingString(.metadataSearchLimit)) ?? 5
        result.method = settingString(.metadataSearchMethod)
        result.queryKey = settingString(.metadataSearchQueryKey)
        result.resultsPath = settingString(.metadataSearchResultsPath)
        result.titlePath = settingString(.metadataSearchTitlePath)
        result.urlPath = settingString(.metadataSearchURLPath)
        result.summaryPath = settingString(.metadataSearchSummaryPath)
        result.parameters = settingString(.metadataSearchParameters)
        return result
    }
    var externalCandidates: [String: [MetadataCandidate]] { metadata.externalCandidates }
    var providerHits: [String: [ProviderSearchHit]] { metadata.providerHits }
    func searchNativeProvider(gameId: String, provider: MetadataProviderKind, keyword: String) {
        metadata.searchNativeProvider(gameId: gameId, provider: provider, keyword: keyword)
    }
    func fetchNativeProvider(gameId: String, provider: MetadataProviderKind, externalID: String, preview: Bool = true) {
        metadata.fetchNativeProvider(gameId: gameId, provider: provider, externalID: externalID, preview: preview)
    }
    func refreshAssociatedWork(gameId: String) {
        guard let work = meta(for: gameId)?.work else { return }
        if !work.isExternal {
            fetchMeta(gameId: gameId, rj: work.rj, refresh: true, category: work.category)
        } else if let source = work.source,
                  let provider = MetadataProviderKind(rawValue: source),
                  [.steam, .vndb, .itch].contains(provider),
                  let externalID = work.externalID ?? work.sourceURLs.first {
            fetchNativeProvider(gameId: gameId, provider: provider, externalID: externalID, preview: false)
        }
    }
    @discardableResult
    func setLocalCover(gameId: String, fileURL: URL) -> Bool {
        guard let game = game(id: gameId) else { return false }
        do {
            let localAddress = try LocalCoverStore.save(sourceFileURL: fileURL, dataDir: dataDir, gameId: gameId)
            var currentMeta: GameDlsiteMeta
            if let existing = meta(for: gameId) {
                currentMeta = existing
            } else {
                var work = DlsiteWork(rj: "", title: game.gameTitle, fetchedAt: ISO8601DateFormatter().string(from: .now))
                work.source = "manual"
                work.externalID = UUID().uuidString
                currentMeta = GameDlsiteMeta(work: work)
            }
            currentMeta.work.coverUrl = localAddress
            if !currentMeta.editedFields.contains("coverUrl") {
                currentMeta.editedFields.append("coverUrl")
            }
            let ok = updateMeta(gameId: gameId, meta: currentMeta)
            if ok { showToast(L("已更新本地封面")) }
            return ok
        } catch {
            operationError = error.localizedDescription
            return false
        }
    }
    func searchExternal(gameId: String, name: String) { metadata.searchExternal(gameId: gameId, name: name) }
    func extractExternal(gameId: String, address: String) { metadata.extractExternal(gameId: gameId, address: address) }
    func prepareManualExternal(gameId: String) { metadata.prepareManualExternal(gameId: gameId) }
    func applyExternalPreview(gameId: String, work: DlsiteWork, edited: Set<String>, syncGameTitle: Bool? = nil) -> Bool {
        guard let original = metadata.metaPreviews[gameId], original.identity == work.identity else { return false }
        let ok = metadata.applyExternalOrDLsitePreview(gameId: gameId, incoming: work, draftEdited: edited, syncGameTitle: syncGameTitle)
        if ok {
            batchMetadata.confirmSaved(gameId: gameId)
            showToast(L("已保存作品信息"))
        }
        return ok
    }

    var gameMeta: [String: GameDlsiteMeta] { library.metadataByGameID }
    var fetchingMeta: Set<String> { metadata.fetchingMeta }
    var metaError: [String: String] { metadata.metaError }
    var searchingGameIDs: Set<String> { metadata.searchingGameIDs }
    var metaPreviews: [String: DlsiteWork] { metadata.metaPreviews }
    var metaNotice: [String: String] { metadata.metaNotice }
    var searchHits: [String: [DLsiteSearch.Hit]] { metadata.searchHits }
    var searchWarnings: [String: [String]] { metadata.searchWarnings }
    var searchKeywordsTried: [String: [String]] { metadata.searchKeywordsTried }
    var searchError: [String: String] { metadata.searchError }
    var lastKeyword: [String: String] { metadata.lastKeyword }
    var batchMetaItems: [BatchMetaItem] { batchMetadata.batchMetaItems }
    var batchMetaRunning: Bool { batchMetadata.batchMetaRunning }
    var batchMetaRefreshAssociated: Bool { batchMetadata.batchMetaRefreshAssociated }

    func meta(for gameId: String) -> GameDlsiteMeta? { library.metadata(for: gameId) }
    func detectRJ(for game: GameRecord) -> [String] { metadata.detectRJ(for: game) }
    func fetchMeta(gameId: String, rj: String, refresh: Bool = false, category: String? = nil, preview: Bool = false) {
        metadata.fetchMeta(gameId: gameId, rj: rj, refresh: refresh, category: category, preview: preview)
    }
    func editMetaField(gameId: String, field: String, value: String?) {
        metadata.editMetaField(gameId: gameId, field: field, value: value)
        if let error = metadata.metaError[gameId] { reportMetadataSaveFailure(error) }
    }
    @discardableResult
    func updateMeta(gameId: String, meta: GameDlsiteMeta) -> Bool {
        let saved = metadata.updateMeta(gameId: gameId, meta: meta)
        if !saved { reportMetadataSaveFailure(metadata.metaError[gameId]) }
        return saved
    }
    func searchMeta(gameId: String, keyword: String, category: String? = nil) {
        metadata.searchMeta(gameId: gameId, keyword: keyword, category: category)
    }
    func selectSearchHit(gameId: String, rj: String) { metadata.selectSearchHit(gameId: gameId, rj: rj) }
    func clearSearch(gameId: String) { metadata.clearSearch(gameId: gameId) }
    func beginManualRJ(gameId: String, autoSearch: Bool = false) {
        manualRJQueue = []
        manualRJQueueIndex = 0
        manualRJAutoSearch = autoSearch
        manualRJFor = gameId
    }

    func beginBatchManualRJQueue(gameIds: [String]) {
        let valid = gameIds.filter { game(id: $0) != nil }
        guard let first = valid.first else { return }
        manualRJQueue = valid
        manualRJQueueIndex = 0
        manualRJAutoSearch = true
        manualRJFor = first
    }

    var manualRJQueueProgress: (current: Int, total: Int)? {
        guard !manualRJQueue.isEmpty, manualRJQueueIndex < manualRJQueue.count else { return nil }
        return (manualRJQueueIndex + 1, manualRJQueue.count)
    }

    func consumeManualRJAutoSearch() -> Bool {
        let value = manualRJAutoSearch
        manualRJAutoSearch = false
        return value
    }

    func advanceManualRJQueue() {
        if let current = manualRJFor { metadata.discardMetaPreview(gameId: current) }
        guard !manualRJQueue.isEmpty else {
            closeManualRJ()
            return
        }
        var nextIndex = manualRJQueueIndex + 1
        while nextIndex < manualRJQueue.count && game(id: manualRJQueue[nextIndex]) == nil {
            nextIndex += 1
        }
        if nextIndex < manualRJQueue.count {
            manualRJQueueIndex = nextIndex
            manualRJAutoSearch = true
            manualRJFor = manualRJQueue[nextIndex]
        } else {
            closeManualRJ()
        }
    }

    func closeManualRJ() {
        if let id = manualRJFor { metadata.discardMetaPreview(gameId: id) }
        manualRJFor = nil
        manualRJQueue = []
        manualRJQueueIndex = 0
        manualRJAutoSearch = false
    }
    func cancelLookup(gameId: String) { metadata.cancelLookup(gameId: gameId) }
    func discardMetaPreview(gameId: String) { metadata.discardMetaPreview(gameId: gameId) }
    @discardableResult
    func applyMetaPreview(gameId: String, syncGameTitle: Bool? = nil) -> Bool {
        guard metadata.applyMetaPreview(gameId: gameId, syncGameTitle: syncGameTitle) else {
            if let error = metadata.metaError[gameId] { reportMetadataSaveFailure(error) }
            return false
        }
        batchMetadata.confirmSaved(gameId: gameId)
        showToast(L("已保存作品信息"))
        return true
    }

    func syncGameTitleToWorkTitle(gameId: String) {
        guard let game = game(id: gameId),
              let workTitle = meta(for: gameId)?.work.title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !workTitle.isEmpty else { return }
        library.syncTitleFromMetadata(id: gameId, title: workTitle, expected: game)
        showToast(L("已同步游戏库名称"))
    }
    func prepareBatchMeta(refreshAssociated: Bool) {
        batchMetadata.prepareBatchMeta(games: filteredGames, refreshAssociated: refreshAssociated)
    }
    func prepareBatchMeta(games: [GameRecord], refreshAssociated: Bool = false) {
        batchMetadata.prepareBatchMeta(games: games, refreshAssociated: refreshAssociated)
    }
    func startBatchMeta(retryFailures: Bool = false) { batchMetadata.startBatchMeta(retryFailures: retryFailures) }
    func cancelBatchMeta() { batchMetadata.cancelBatchMeta() }
    /// 收起弹窗但允许批量任务在后台继续执行。
    func hideBatchMetaSheet() {
        closeManualRJ()
        isBatchMetaPresented = false
    }
    /// 停止批量任务并关闭弹窗。
    func closeBatchMeta() {
        cancelBatchMeta()
        closeManualRJ()
        isBatchMetaPresented = false
    }

    var batchMetaProcessedCount: Int {
        batchMetaItems.filter { $0.state != .pending && $0.state != .running }.count
    }
}

// MARK: - 列表 / 卡片展示派生

extension AppStore {
    func displayTitle(for game: GameRecord) -> String { game.gameTitle }

    /// 返回作品图片。列表和卡片使用主封面；详情 Hero 优先使用刮削到的首张展示图。
    func artworkURL(for game: GameRecord, preferPreview: Bool = false) -> URL? {
        let work = meta(for: game.id)?.work
        let address: String?
        if preferPreview {
            address = work?.sampleImageURLs.first ?? work?.coverUrl
        } else {
            address = work?.coverUrl ?? work?.sampleImageURLs.first
        }
        // 作品没有真实图片时返回空值，由界面处理缺图状态。
        guard let address else { return nil }
        if LocalCoverStore.isLocalCover(address) {
            return LocalCoverStore.fileURL(for: address, dataDir: dataDir)
        }
        guard let normalized = work?.isExternal == true ? MetadataNetwork.publicURL(address)?.absoluteString : DLsiteParser.normalizeCoverUrl(address) else { return nil }
        return URL(string: normalized)
    }
}
