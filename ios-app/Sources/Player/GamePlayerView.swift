import SwiftUI
import TsumigeyaCore
import UIKit

struct GamePlayerView: View {
    @Bindable var store: IOSAppStore
    let session: IOSAppStore.ActivePlaySession

    @State private var server: LocalGameServer?
    @State private var launchURL: URL?
    @State private var startupError: String?
    @State private var showTouchOverlay = true
    @State private var showMenuBar = false
    @State private var showDisplaySheet = false
    @State private var showLiveTrainerSheet = false
    @State private var displayMode = "fit"
    @State private var displayScale = 1.0
    @State private var webViewBox = WebViewControllerBox()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch session.mode {
            case .native(let kind, let gameDir):
                NativeGamePlayerView(kind: kind, gameDir: gameDir) {
                    closePlayer()
                }
                .ignoresSafeArea()

            default:
                if let startupError {
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.yellow)
                        Text(startupError)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                        Button(L("返回游戏库")) { closePlayer() }
                            .buttonStyle(.borderedProminent)
                    }
                } else if let launchURL, let server {
                    GameWebView(
                        url: launchURL,
                        sessionToken: server.sessionToken,
                        enableRMSaveBridge: isRPGMakerMode,
                        enableAssistBridge: isAssistEnabledMode,
                        webViewRef: webViewBox,
                        onRequestClose: { closePlayer() })
                    .ignoresSafeArea()

                    if showTouchOverlay {
                        TouchControlOverlay(webViewBox: webViewBox)
                    }
                } else {
                    ProgressView(L("正在启动游戏…"))
                        .tint(.white)
                        .foregroundStyle(.white)
                }
            }

            floatingToolbar
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .task {
            UIApplication.shared.isIdleTimerDisabled = true
            await startWebServerIfNeeded()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            server?.stop()
            server = nil
        }
        .sheet(isPresented: $showDisplaySheet) {
            displaySettingsSheet
                .presentationDetents([.height(270)])
        }
        .sheet(isPresented: $showLiveTrainerSheet) {
            IOSLiveTrainerSheet(game: session.game)
        }
    }

    private var isRPGMakerMode: Bool {
        if case .webRPGMaker = session.mode { return true }
        return false
    }

    private var isAssistEnabledMode: Bool {
        switch session.mode {
        case .webRPGMaker, .webTyrano, .webGenericHTML: return true
        default: return false
        }
    }

    private var isNativeMkxpzMode: Bool {
        if case .native(.mkxpz, _) = session.mode { return true }
        return false
    }

    private var floatingToolbar: some View {
        VStack {
            HStack {
                Spacer()
                if showMenuBar {
                    HStack(spacing: 10) {
                        Button {
                            showTouchOverlay.toggle()
                        } label: {
                            Image(systemName: showTouchOverlay ? "gamecontroller.fill" : "gamecontroller")
                        }
                        Button {
                            showDisplaySheet = true
                        } label: {
                            Image(systemName: "aspectratio")
                        }
                        if isAssistEnabledMode {
                            Button {
                                webViewBox.toggleAssistPanel()
                            } label: {
                                Image(systemName: "wand.and.stars")
                            }
                        } else if isNativeMkxpzMode {
                            Button {
                                showLiveTrainerSheet = true
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                            }
                        }
                        Button {
                            webViewBox.reload()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        Button(role: .destructive) {
                            closePlayer()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }
                        Button {
                            withAnimation { showMenuBar = false }
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                } else {
                    Button {
                        withAnimation { showMenuBar = true }
                    } label: {
                        Image(systemName: "line.3.horizontal.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
            }
            .padding(.top, 12)
            .padding(.trailing, 14)
            Spacer()
        }
    }

    private func startWebServerIfNeeded() async {
        let contentRoot: URL
        let entryPath: String
        var easyRPGDir: URL?

        switch session.mode {
        case .webRPGMaker(_, let dir, let html):
            contentRoot = dir
            entryPath = "/\(html)"
        case .webTyrano(let dir, let html):
            contentRoot = dir
            entryPath = "/\(html)"
        case .webGenericHTML(let dir, let html):
            contentRoot = dir
            entryPath = "/\(html)"
        case .easyRPGWasm(let gameDir):
            contentRoot = gameDir
            entryPath = "/__tsumigeya__/easyrpg/index.html"
            easyRPGDir = await EasyRPGWebRuntimeManager.shared.runtimeDirectory(dataDir: store.dataDir)
        case .native, .unavailable:
            return
        }

        let saveDir = resolveSaveDirectory(contentRoot: contentRoot)
        let gameRecord = session.game
        let appStore = store

        let localServer = LocalGameServer(
            contentRoot: contentRoot,
            saveDirectory: saveDir,
            easyRPGRuntimeDir: easyRPGDir,
            onMissingTexts: { missing in
                try? await appStore.translateMissingTexts(missing, for: gameRecord)
            })

        do {
            let port = try await localServer.start()
            server = localServer
            launchURL = URL(string: "http://127.0.0.1:\(port)\(entryPath)")
        } catch {
            startupError = L("启动本地游戏服务失败：%@", error.localizedDescription)
        }
    }

    private func resolveSaveDirectory(contentRoot: URL) -> URL {
        if let detected = SaveStore.list(
            gamePath: session.game.gamePath,
            engine: session.game.gameEngine,
            overrideDirectory: session.game.saveDirectoryOverride,
            gameTitle: session.game.gameTitle
        ).dir {
            return URL(fileURLWithPath: detected, isDirectory: true)
        }
        return contentRoot.appendingPathComponent("save", isDirectory: true)
    }

    private func closePlayer() {
        server?.stop()
        server = nil
        Task { await store.finishActiveSession() }
    }

    private var displaySettingsSheet: some View {
        NavigationStack {
            Form {
                Section(L("画面比例模式")) {
                    Picker(L("显示模式"), selection: $displayMode) {
                        Text(L("自适应（保持比例）")).tag("fit")
                        Text(L("铺满屏幕")).tag("fill")
                        Text(L("像素锐利")).tag("pixel")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: displayMode) { _, newValue in
                        webViewBox.applyDisplay(mode: newValue, scale: displayScale)
                    }
                }
                Section(L("画面缩放（%lld%%）", Int((displayScale * 100).rounded()))) {
                    Slider(value: $displayScale, in: 0.75...1.25, step: 0.05)
                        .onChange(of: displayScale) { _, newValue in
                            webViewBox.applyDisplay(mode: displayMode, scale: newValue)
                        }
                    Button(L("重置为 100% 自适应")) {
                        displayMode = "fit"
                        displayScale = 1.0
                        webViewBox.applyDisplay(mode: displayMode, scale: displayScale)
                    }
                }
            }
            .navigationTitle(L("画面与缩放"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("完成")) { showDisplaySheet = false }
                }
            }
        }
    }
}

struct NativeGamePlayerView: UIViewControllerRepresentable {
    let kind: NativeEngineKind
    let gameDir: URL
    let onExit: () -> Void

    func makeUIViewController(context: Context) -> UIViewController {
        NativeRuntimeBridge.makeViewController(kind: kind, gameDir: gameDir, onExit: onExit)
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}
