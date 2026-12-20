import SwiftUI
import TsumigeyaCore

struct LanTransferSheet: View {
    @Environment(AppStore.self) private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var server: LanTransferServer?
    @State private var listeningPort: UInt16 = 0
    @State private var pin: String = LanNetworkInfo.generatePIN()
    @State private var localIPs: [String] = LanNetworkInfo.localIPv4Addresses()

    @State private var peerHost = ""
    @State private var peerPort = ""
    @State private var peerPIN = ""
    @State private var peerInfo: LanPeerInfo?
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var isBusy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("局域网互传（Mac ↔ iOS）"))
                        .font(.title3.bold())
                    Text(L("在同一 Wi-Fi 下通过 6 位配对码直传兼容游戏与安全存档包，不经过云端。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L("完成")) {
                    stopServer()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            Divider()

            GroupBox(L("本机分享服务（供 iPhone / iPad 拉取）")) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        if server != nil {
                            Label(L("服务运行中"), systemImage: "dot.radiowaves.left.and.right")
                                .foregroundStyle(.green)
                                .font(.subheadline.weight(.medium))
                        } else {
                            Label(L("未开启"), systemImage: "antenna.radiowaves.left.and.right.slash")
                                .foregroundStyle(.secondary)
                                .font(.subheadline)
                        }
                        Spacer()
                        Button(server == nil ? L("开启局域网分享") : L("停止分享")) {
                            if server == nil {
                                startServer()
                            } else {
                                stopServer()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    if server != nil {
                        HStack(spacing: 20) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("本机地址"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text("\(localIPs.first ?? "127.0.0.1"):\(listeningPort)")
                                    .font(.body.monospaced().bold())
                                    .textSelection(.enabled)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("6 位配对码"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(pin)
                                    .font(.title3.monospaced().bold())
                                    .foregroundStyle(Color.accentColor)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
                .padding(6)
            }

            GroupBox(L("连接对端设备同步存档")) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        TextField(L("对端 IP（如 192.168.1.20）"), text: $peerHost)
                            .textFieldStyle(.roundedBorder)
                        TextField(L("端口"), text: $peerPort)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                        TextField(L("配对码"), text: $peerPIN)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 96)
                        Button(L("连接")) {
                            Task { await connectPeer() }
                        }
                        .disabled(isBusy || peerHost.isEmpty || peerPort.isEmpty || peerPIN.isEmpty)
                    }

                    if let peerInfo {
                        Text(String(format: L("已连接：%@（%lld 部作品）"), peerInfo.deviceName, peerInfo.games.count))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)

                        ScrollView {
                            VStack(spacing: 6) {
                                ForEach(peerInfo.games) { remote in
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(remote.title)
                                                .font(.subheadline.weight(.medium))
                                            Text(remote.engine)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if let local = matchingLocalGame(for: remote) {
                                            Button(L("拉取存档")) {
                                                Task { await pullSave(remote: remote, into: local) }
                                            }
                                            .disabled(isBusy || !remote.hasSaves)
                                            Button(L("推送存档")) {
                                                Task { await pushSave(local: local, to: remote) }
                                            }
                                            .disabled(isBusy)
                                        } else {
                                            Text(L("本机无同名作品"))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                    Divider()
                                }
                            }
                        }
                        .frame(maxHeight: 190)
                    }
                }
                .padding(6)
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.green)
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(20)
        .frame(width: 560)
        .onDisappear {
            stopServer()
        }
    }

    private func startServer() {
        errorMessage = nil
        statusMessage = nil
        localIPs = LanNetworkInfo.localIPv4Addresses()
        let freshPIN = LanNetworkInfo.generatePIN()
        pin = freshPIN

        let snapshots: [LanTransferServer.GameSnapshot] = store.games.map { game in
            let meta = store.library.metadata(for: game.id)
            let prefix = WineRuntime.canonicalEngine(game.gameEngine) == "wine"
                ? WineRuntime.prefix(
                    dataDir: store.dataDir,
                    folder: DetectPath.gameDirForFiles(game.gamePath),
                    gameID: game.wineEnvironmentIdentity
                )
                : nil
            return LanTransferServer.GameSnapshot(
                record: game,
                dlsiteCode: meta?.work.rj,
                isRunning: store.runningGames[game.id] != nil,
                winePrefix: prefix
            )
        }

        let srv = LanTransferServer(
            deviceName: ProcessInfo.processInfo.hostName,
            platform: "macos",
            pin: freshPIN,
            gamesProvider: { snapshots }
        )
        Task {
            do {
                let bound = try await srv.start(advertiseBonjour: true)
                await MainActor.run {
                    self.server = srv
                    self.listeningPort = bound
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func stopServer() {
        server?.stop()
        server = nil
        listeningPort = 0
    }

    private func connectPeer() async {
        guard let port = UInt16(peerPort.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            errorMessage = LanTransferError.invalidAddress.errorDescription
            return
        }
        isBusy = true
        errorMessage = nil
        statusMessage = nil
        defer { isBusy = false }
        do {
            peerInfo = try await LanTransferClient.fetchInfo(host: peerHost, port: port, pin: peerPIN)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func matchingLocalGame(for remote: LanSharedGame) -> GameRecord? {
        if let code = remote.dlsiteCode, !code.isEmpty,
           let matched = store.games.first(where: { store.library.metadata(for: $0.id)?.work.rj == code }) {
            return matched
        }
        return store.games.first { $0.gameTitle.caseInsensitiveCompare(remote.title) == .orderedSame }
    }

    private func pullSave(remote: LanSharedGame, into local: GameRecord) async {
        guard let port = UInt16(peerPort.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        isBusy = true
        errorMessage = nil
        statusMessage = nil
        defer { isBusy = false }

        let tempZip = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-pull-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: tempZip) }

        do {
            try await LanTransferClient.downloadSaveZip(host: peerHost, port: port, pin: peerPIN, gameID: remote.id, to: tempZip)
            let result = SaveArchiveIO.importArchive(
                archivePath: tempZip.path,
                gamePath: local.gamePath,
                engine: local.gameEngine,
                overrideDirectory: local.saveDirectoryOverride,
                gameTitle: local.gameTitle,
                isRunning: store.runningGames[local.id] != nil
            )
            switch result {
            case .success(let imported):
                statusMessage = String(format: L("已拉取并导入「%@」的 %lld 个存档文件（原存档已备份）。"), local.gameTitle, imported.files.count)
            case .failure(let err):
                errorMessage = err.message
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func pushSave(local: GameRecord, to remote: LanSharedGame) async {
        guard let port = UInt16(peerPort.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        isBusy = true
        errorMessage = nil
        statusMessage = nil
        defer { isBusy = false }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-push-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let exported = SaveArchiveIO.export(
            gamePath: local.gamePath,
            engine: local.gameEngine,
            gameTitle: local.gameTitle,
            outputDir: tempDir.path,
            isRunning: store.runningGames[local.id] != nil,
            overrideDirectory: local.saveDirectoryOverride
        )
        switch exported {
        case .failure(let err):
            errorMessage = err.message
        case .success(let res):
            do {
                let count = try await LanTransferClient.uploadSaveZip(
                    host: peerHost, port: port, pin: peerPIN, gameID: remote.id,
                    archiveURL: URL(fileURLWithPath: res.archivePath)
                )
                statusMessage = String(format: L("已将「%@」的 %lld 个存档文件推送至对端。"), local.gameTitle, count)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
