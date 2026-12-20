import SwiftUI
import TsumigeyaCore
import UIKit

struct LanTransferSheet: View {
    @Bindable var store: IOSAppStore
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
        NavigationStack {
            Form {
                Section(L("连接 Mac / 其他设备")) {
                    TextField(L("对端 IP（如 192.168.1.10）"), text: $peerHost)
                        .keyboardType(.decimalPad)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField(L("端口"), text: $peerPort)
                        .keyboardType(.numberPad)
                    TextField(L("6 位配对码"), text: $peerPIN)
                        .keyboardType(.numberPad)

                    Button {
                        Task { await connectPeer() }
                    } label: {
                        HStack {
                            Text(L("连接并获取游戏库"))
                            Spacer()
                            if isBusy { ProgressView() }
                        }
                    }
                    .disabled(isBusy || peerHost.isEmpty || peerPort.isEmpty || peerPIN.isEmpty)
                }

                if let peerInfo {
                    Section(L("对端作品（%@）", peerInfo.deviceName)) {
                        ForEach(peerInfo.games) { remote in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(remote.title)
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    Text(remote.engine)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                HStack(spacing: 10) {
                                    Button(L("下载游戏")) {
                                        Task { await pullGame(remote) }
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                    .disabled(isBusy || !remote.iosCompatible)

                                    if let local = matchingLocalGame(for: remote) {
                                        Button(L("拉取存档")) {
                                            Task { await pullSave(remote: remote, into: local) }
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .disabled(isBusy || !remote.hasSaves)

                                        Button(L("推送存档")) {
                                            Task { await pushSave(local: local, to: remote) }
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .disabled(isBusy)
                                    }
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section(L("本机局域网服务（供 Mac 连接）")) {
                    Button(server == nil ? L("开启本机接收服务") : L("停止服务")) {
                        if server == nil {
                            startServer()
                        } else {
                            stopServer()
                        }
                    }
                    if server != nil {
                        LabeledContent(L("本机地址")) {
                            Text("\(localIPs.first ?? "127.0.0.1"):\(listeningPort)")
                                .monospaced()
                                .textSelection(.enabled)
                        }
                        LabeledContent(L("6 位配对码")) {
                            Text(pin)
                                .font(.headline.monospaced())
                                .foregroundStyle(IOSTheme.accent)
                                .textSelection(.enabled)
                        }
                    }
                }

                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(L("局域网互传"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("完成")) {
                        stopServer()
                        dismiss()
                    }
                }
            }
            .onDisappear {
                stopServer()
            }
        }
    }

    private func startServer() {
        errorMessage = nil
        statusMessage = nil
        localIPs = LanNetworkInfo.localIPv4Addresses()
        let freshPIN = LanNetworkInfo.generatePIN()
        pin = freshPIN

        let snapshots = store.games.map { game in
            LanTransferServer.GameSnapshot(
                record: game,
                dlsiteCode: store.metadataByGameID[game.id]?.work.rj,
                isRunning: store.activeSession?.game.id == game.id
            )
        }
        let srv = LanTransferServer(
            deviceName: UIDevice.current.name,
            platform: "ios",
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
           let matched = store.games.first(where: { store.metadataByGameID[$0.id]?.work.rj == code }) {
            return matched
        }
        return store.games.first { $0.gameTitle.caseInsensitiveCompare(remote.title) == .orderedSame }
    }

    private func pullGame(_ remote: LanSharedGame) async {
        guard let port = UInt16(peerPort.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
        isBusy = true
        errorMessage = nil
        statusMessage = L("正在下载「%@」…", remote.title)
        defer { isBusy = false }

        let safeName = remote.title.replacingOccurrences(of: #"[/\\:*?"<>|]"#, with: "_", options: .regularExpression)
        let tempZip = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeName.isEmpty ? "game" : safeName)-\(UUID().uuidString.prefix(6)).zip")
        defer { try? FileManager.default.removeItem(at: tempZip) }

        do {
            try await LanTransferClient.downloadGameZip(host: peerHost, port: port, pin: peerPIN, gameID: remote.id, to: tempZip)
            await store.importGame(from: tempZip)
            statusMessage = L("已从局域网下载并导入「%@」。", remote.title)
        } catch {
            errorMessage = error.localizedDescription
        }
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
                isRunning: store.activeSession?.game.id == local.id
            )
            switch result {
            case .success(let imported):
                statusMessage = L("已导入「%@」的 %lld 个存档文件（原存档已备份）。", local.gameTitle, imported.files.count)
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
            isRunning: store.activeSession?.game.id == local.id,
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
                statusMessage = L("已将「%@」的 %lld 个存档文件推送至对端。", local.gameTitle, count)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
