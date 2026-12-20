import SwiftUI
import TsumigeyaCore
import UIKit

struct GamePlayerView: View {
    @Bindable var store: IOSAppStore
    let session: IOSAppStore.ActivePlaySession

    @State private var server: LocalGameServer?
    @State private var launchURL: URL?
    @State private var startupError: String?
    @State private var loadingStatusText = L("正在启动游戏…")
    @State private var webProcessCrashed = false
    @State private var showTouchOverlay = true
    @State private var showMenuBar = false
    @State private var showDisplaySheet = false
    @State private var showLiveTrainerSheet = false
    @State private var displayMode = "fit"
    @State private var displayScale = 1.0
    @State private var webViewBox = WebViewControllerBox()
    @State private var controllerBridge: GameControllerBridge?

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
                        enableWasmSaveBridge: isWasmSaveBridgeMode,
                        enableAssistBridge: isAssistEnabledMode,
                        webViewRef: webViewBox,
                        onRequestClose: { closePlayer() },
                        onProcessTerminated: { webProcessCrashed = true })
                    .ignoresSafeArea()

                    if showTouchOverlay && !webProcessCrashed {
                        TouchControlOverlay(webViewBox: webViewBox)
                    }

                    if webProcessCrashed {
                        VStack(spacing: 16) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.largeTitle)
                                .foregroundStyle(.yellow)
                            Text(L("游戏渲染进程已中断，可能因内存占用超出 iOS 限制。"))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal)
                            HStack(spacing: 12) {
                                Button(L("重新加载")) {
                                    webProcessCrashed = false
                                    webViewBox.reload()
                                }
                                .buttonStyle(.borderedProminent)
                                Button(L("返回游戏库")) { closePlayer() }
                                    .buttonStyle(.bordered)
                                    .tint(.white)
                            }
                        }
                        .padding(24)
                        .background(Color.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 18))
                        .padding(.horizontal, 24)
                    }
                } else {
                    ProgressView(loadingStatusText)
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
            let bridge = GameControllerBridge(webViewBox: webViewBox)
            bridge.onConnectionChanged = { connected in
                if connected { showTouchOverlay = false }
            }
            bridge.start()
            controllerBridge = bridge
            await startWebServerIfNeeded()
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            controllerBridge?.stop()
            controllerBridge = nil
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

    private var isWasmSaveBridgeMode: Bool {
        switch session.mode {
        case .renPyWasm, .godotWasm: return true
        default: return false
        }
    }

    private var isAssistEnabledMode: Bool {
        switch session.mode {
        case .webRPGMaker, .webTyrano, .webGenericHTML: return true
        default: return false
        }
    }

    private var isNativeMode: Bool {
        if case .native = session.mode { return true }
        return false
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
                    HStack(spacing: 4) {
                        if !isNativeMode {
                            toolbarItem(
                                icon: showTouchOverlay ? "gamecontroller.fill" : "gamecontroller",
                                label: L("触屏"),
                                tint: showTouchOverlay ? IOSTheme.accent : .white
                            ) {
                                showTouchOverlay.toggle()
                            }
                            toolbarItem(icon: "aspectratio", label: L("画面")) {
                                showDisplaySheet = true
                            }
                        }
                        if isAssistEnabledMode {
                            toolbarItem(icon: "wand.and.stars", label: L("辅助")) {
                                webViewBox.toggleAssistPanel()
                            }
                        } else if isNativeMkxpzMode {
                            toolbarItem(icon: "slider.horizontal.3", label: L("修改器")) {
                                showLiveTrainerSheet = true
                            }
                        }
                        if !isNativeMode {
                            toolbarItem(icon: "arrow.clockwise", label: L("重载")) {
                                webViewBox.reload()
                            }
                        }
                        toolbarItem(icon: "xmark.circle.fill", label: L("退出"), tint: .red) {
                            closePlayer()
                        }
                        Divider()
                            .frame(height: 24)
                            .overlay(.white.opacity(0.22))
                            .padding(.horizontal, 2)
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) { showMenuBar = false }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(width: 30, height: 40)
                        }
                        .accessibilityLabel(L("收起菜单"))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.84), in: RoundedRectangle(cornerRadius: 16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
                } else {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { showMenuBar = true }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "line.3.horizontal")
                                .font(.subheadline.weight(.semibold))
                            Text(L("菜单"))
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.66), in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(.white.opacity(0.24), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
                    }
                }
            }
            .padding(.top, 12)
            .padding(.trailing, 14)
            Spacer()
        }
    }

    private func toolbarItem(
        icon: String,
        label: String,
        tint: Color = .white,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .frame(minWidth: 44, minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func startWebServerIfNeeded() async {
        let contentRoot: URL
        let entryPath: String
        var easyRPGDir: URL?
        var renPyDir: URL?
        var renPyGameZip: URL?
        var godotDir: URL?
        var godotPack: GodotPackInfo?
        var ruffleDir: URL?
        var ruffleSWF: String?
        var asarURL: URL?

        switch session.mode {
        case .webRPGMaker(_, let dir, let html):
            contentRoot = dir
            entryPath = "/\(html)"
        case .webTyrano(let dir, let html, let asar):
            contentRoot = dir
            entryPath = "/\(html)"
            asarURL = asar
        case .webGenericHTML(let dir, let html):
            contentRoot = dir
            entryPath = "/\(html)"
        case .easyRPGWasm(let gameDir):
            contentRoot = gameDir
            entryPath = "/__tsumigeya__/easyrpg/index.html"
            easyRPGDir = await EasyRPGWebRuntimeManager.shared.runtimeDirectory(dataDir: store.dataDir)
        case .renPyWasm(let gameDir):
            contentRoot = gameDir
            entryPath = "/__tsumigeya__/renpy/index.html"
            renPyDir = await RenPyWebRuntimeManager.shared.runtimeDirectory(dataDir: store.dataDir)
            loadingStatusText = L("正在准备 Ren'Py 游戏数据…")
            do {
                renPyGameZip = try await RenPyWebRuntimeManager.shared.prepareGameZip(
                    gameID: session.game.id,
                    gameDir: gameDir,
                    dataDir: store.dataDir)
            } catch {
                startupError = error.localizedDescription
                return
            }
        case .godotWasm(let gameDir, let pack):
            contentRoot = gameDir
            entryPath = "/__tsumigeya__/godot/index.html"
            godotDir = await GodotWebRuntimeManager.shared.runtimeDirectory(slot: pack.runtimeSlot, dataDir: store.dataDir)
            godotPack = pack
        case .ruffleWasm(let gameDir, let swfFile):
            contentRoot = gameDir
            entryPath = "/__tsumigeya__/ruffle/index.html"
            ruffleDir = await RuffleWebRuntimeManager.shared.runtimeDirectory(dataDir: store.dataDir)
            ruffleSWF = swfFile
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
            renPyRuntimeDir: renPyDir,
            renPyGameZipURL: renPyGameZip,
            godotRuntimeDir: godotDir,
            godotPackInfo: godotPack,
            ruffleRuntimeDir: ruffleDir,
            ruffleSWFFile: ruffleSWF,
            asarArchiveURL: asarURL,
            preferredPort: LocalGameServer.stablePort(for: gameRecord.id),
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
        switch session.mode {
        case .renPyWasm:
            return contentRoot.appendingPathComponent("game/saves", isDirectory: true)
        case .godotWasm:
            return contentRoot.appendingPathComponent("saves", isDirectory: true)
        default:
            return contentRoot.appendingPathComponent("save", isDirectory: true)
        }
    }

    private func closePlayer() {
        if isWasmSaveBridgeMode {
            webViewBox.flushWasmSaves()
        }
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
