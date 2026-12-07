import Foundation
import TsumigeyaCore

extension IOSAppStore {

    func searchMetadata(provider: MetadataProviderKind, keyword: String) async throws -> [ProviderSearchHit] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        switch provider {
        case .dlsite:
            guard let service = dlsiteService else { return [] }
            let result = await service.search(keyword: trimmed, category: "maniax", language: metadataPreferredLanguage)
            switch result {
            case .success(let hits):
                return hits.map { hit in
                    ProviderSearchHit(
                        provider: .dlsite,
                        externalID: hit.rj,
                        title: hit.title,
                        subtitle: hit.circle,
                        coverUrl: hit.coverUrl,
                        pageUrl: DLsiteService.pageURL(category: hit.category ?? "maniax", rj: hit.rj, language: metadataPreferredLanguage))
                }
            case .failure(let error):
                throw MetadataFailure(error.message)
            }

        case .steam, .vndb, .itch:
            return try await nativeMetadataService.search(
                provider: provider,
                keyword: trimmed,
                language: metadataPreferredLanguage)

        case .aiManual:
            return []
        }
    }

    /// 根据用户粘贴的编号或链接直接抓取（DLsite RJ / Steam / VNDB / itch.io）。
    func fetchDirectWork(input: String) async throws -> DlsiteWork {
        guard let ref = DirectWorkReference.detect(input) else {
            throw MetadataFailure(L("无法识别的编号或链接。支持 DLsite RJ 号、Steam、VNDB 或 itch.io 链接。"))
        }
        switch ref {
        case .dlsite(let rj, let category):
            guard let service = dlsiteService else {
                throw MetadataFailure(L("元数据服务尚未就绪。"))
            }
            let result = await service.fetchWork(
                rj: rj,
                category: category ?? "maniax",
                refresh: true,
                language: metadataPreferredLanguage)
            switch result {
            case .success(let work): return work
            case .failure(let err): throw MetadataFailure(err.message)
            }
        case .steam(let appID):
            return try await nativeMetadataService.fetch(provider: .steam, externalID: appID, language: metadataPreferredLanguage)
        case .vndb(let id):
            return try await nativeMetadataService.fetch(provider: .vndb, externalID: id, language: metadataPreferredLanguage)
        case .itch(let url):
            return try await nativeMetadataService.fetch(provider: .itch, externalID: url, language: metadataPreferredLanguage)
        }
    }

    func fetchProviderHit(_ hit: ProviderSearchHit) async throws -> DlsiteWork {
        switch hit.provider {
        case .dlsite:
            guard let service = dlsiteService else {
                throw MetadataFailure(L("元数据服务尚未就绪。"))
            }
            let result = await service.fetchWork(rj: hit.externalID, refresh: true, language: metadataPreferredLanguage)
            switch result {
            case .success(let work): return work
            case .failure(let err): throw MetadataFailure(err.message)
            }
        case .steam, .vndb, .itch:
            return try await nativeMetadataService.fetch(
                provider: hit.provider,
                externalID: hit.externalID,
                language: metadataPreferredLanguage)
        case .aiManual:
            throw MetadataFailure(L("不支持直接抓取该来源。"))
        }
    }

    /// 保存刮削或手动编辑的作品元数据，严格保留用户手动修改过的字段，不覆盖手改内容。
    func saveMetadata(_ work: DlsiteWork, for game: GameRecord, editedFields: [String]? = nil) async {
        guard !dataDir.isEmpty, self.game(id: game.id) == game else { return }

        let existing = metadataByGameID[game.id]
        let mergedWork: DlsiteWork
        let finalEdited: [String]
        if let editedFields {
            mergedWork = work
            finalEdited = editedFields
        } else if let existing {
            mergedWork = Self.mergePreservingEdited(existing: existing, incoming: work)
            finalEdited = existing.editedFields
        } else {
            mergedWork = work
            finalEdited = []
        }

        let meta = GameDlsiteMeta(work: mergedWork, editedFields: finalEdited)
        if let err = GameMetaStore.save(dataDir: dataDir, gameId: game.id, meta: meta) {
            errorBanner = err
            return
        }

        if let title = mergedWork.title, !title.isEmpty {
            let file = GameLibraryFile(dataDir: dataDir)
            _ = try? file.syncTitleFromMetadata(id: game.id, title: title, expected: game)
        }

        await reloadLibrary()
    }

    func saveCustomCover(data: Data, for game: GameRecord) async {
        guard !dataDir.isEmpty, self.game(id: game.id) == game else { return }
        do {
            let oldCover = metadataByGameID[game.id]?.work.coverUrl
            let newAddress = try LocalCoverStore.save(data: data, dataDir: dataDir, gameId: game.id)
            var work = metadataByGameID[game.id]?.work ?? DlsiteWork(rj: "", title: game.gameTitle, fetchedAt: PlayStatsStore.isoString(from: Date()))
            work.coverUrl = newAddress
            var edited = Set(metadataByGameID[game.id]?.editedFields ?? [])
            edited.insert("coverUrl")
            await saveMetadata(work, for: game, editedFields: Array(edited).sorted())
            if let oldCover, oldCover != newAddress, LocalCoverStore.isLocalCover(oldCover) {
                let keepName = String(newAddress.dropFirst(LocalCoverStore.schemePrefix.count))
                LocalCoverStore.remove(dataDir: dataDir, gameId: game.id, keeping: keepName)
                ArtworkCache.shared.invalidate("\(dataDir)|\(oldCover)")
            }
            ArtworkCache.shared.invalidate("\(dataDir)|\(newAddress)")
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    /// 批量自动识别带有明确 RJ 编号或 Steam AppID 的未补全作品（不自动猜测搜索首条）。
    func runBatchDirectMetadataFetch() async {
        guard !isBatchRunning, !dataDir.isEmpty else { return }
        let targets = games.filter { metadataByGameID[$0.id] == nil }
        guard !targets.isEmpty else {
            statusBanner = L("全部作品均已有元数据。")
            return
        }

        isBatchRunning = true
        batchCompleted = 0
        batchTotal = targets.count
        defer {
            isBatchRunning = false
            batchProgressText = ""
        }

        var succeeded = 0
        for game in targets {
            batchProgressText = game.gameTitle
            let folder = DetectPath.gameDirForFiles(game.gamePath)
            let directInput = RJNumber.candidates(in: game.gameTitle).first
                ?? RJNumber.candidates(in: (folder as NSString).lastPathComponent).first
                ?? DirectWorkReference.detectSteamAppID(inGamePath: game.gamePath).map { "steam:\($0)" }

            if let directInput, let work = try? await fetchDirectWork(input: directInput) {
                await saveMetadata(work, for: game)
                succeeded += 1
            }
            batchCompleted += 1
        }
        statusBanner = L("批量补全完成：成功 %lld / %lld（其余无明确编号的作品请手动检索确认）。", succeeded, targets.count)
    }

    private static func mergePreservingEdited(existing: GameDlsiteMeta, incoming: DlsiteWork) -> DlsiteWork {
        var result = incoming
        let edited = Set(existing.editedFields)
        if edited.contains("title") { result.title = existing.work.title }
        if edited.contains("titleSub") { result.titleSub = existing.work.titleSub }
        if edited.contains("circle") { result.circle = existing.work.circle }
        if edited.contains("coverUrl") { result.coverUrl = existing.work.coverUrl }
        if edited.contains("workType") { result.workType = existing.work.workType }
        if edited.contains("ageRating") { result.ageRating = existing.work.ageRating }
        if edited.contains("description") { result.description = existing.work.description }
        if edited.contains("tags") { result.tags = existing.work.tags }
        if edited.contains("releaseDate") { result.releaseDate = existing.work.releaseDate }
        if edited.contains("series") { result.series = existing.work.series }
        return result
    }
}
