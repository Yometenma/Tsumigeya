import SwiftUI
import UIKit
import WebKit

struct GameWebView: UIViewRepresentable {
    let url: URL
    let sessionToken: String
    let enableRMSaveBridge: Bool
    var enableWasmSaveBridge: Bool = false
    let enableAssistBridge: Bool
    let webViewRef: WebViewControllerBox
    let onRequestClose: () -> Void
    var onProcessTerminated: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(onRequestClose: onRequestClose, onProcessTerminated: onProcessTerminated)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.allowsAirPlayForMediaPlayback = false

        let userContent = WKUserContentController()
        userContent.add(context.coordinator, name: "tsumigeyaClose")
        let tokenScript = WKUserScript(
            source: "window.__TSUMIGEYA_TOKEN__ = '\(sessionToken)'; window.TsumigeyaIOSBridge = { token: '\(sessionToken)' };",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true)
        userContent.addUserScript(tokenScript)

        if enableRMSaveBridge, let script = Self.loadBundledScript("rm-save-bridge") {
            userContent.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if enableWasmSaveBridge, let script = Self.loadBundledScript("wasm-save-bridge") {
            userContent.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        if enableAssistBridge, let script = Self.loadBundledScript("ios-assist-bridge") {
            userContent.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        if let touchScript = Self.loadBundledScript("touch-input-bridge") {
            userContent.addUserScript(WKUserScript(source: touchScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }

        config.userContentController = userContent

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.uiDelegate = context.coordinator
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = true
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.allowsBackForwardNavigationGestures = false

        webViewRef.webView = webView
        webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "tsumigeyaClose")
        uiView.stopLoading()
        uiView.loadHTMLString("", baseURL: nil)
    }

    final class Coordinator: NSObject, WKUIDelegate, WKNavigationDelegate, WKScriptMessageHandler {
        private let onRequestClose: () -> Void
        private let onProcessTerminated: (() -> Void)?
        private var didClose = false

        init(onRequestClose: @escaping () -> Void, onProcessTerminated: (() -> Void)?) {
            self.onRequestClose = onRequestClose
            self.onProcessTerminated = onProcessTerminated
        }

        private func triggerClose() {
            guard !didClose else { return }
            didClose = true
            DispatchQueue.main.async { [onRequestClose] in
                onRequestClose()
            }
        }

        func webViewDidClose(_ webView: WKWebView) {
            triggerClose()
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            DispatchQueue.main.async { [onProcessTerminated] in
                onProcessTerminated?()
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "tsumigeyaClose" {
                triggerClose()
            }
        }
    }

    private static func loadBundledScript(_ name: String) -> String? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "js") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}

@MainActor
final class WebViewControllerBox {
    weak var webView: WKWebView?

    func sendKeyDown(_ key: String, code: String, keyCode: Int) {
        let js = "window.__tsumigeyaTouch && window.__tsumigeyaTouch.keyDown('\(key)', '\(code)', \(keyCode));"
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    func sendKeyUp(_ key: String, code: String, keyCode: Int) {
        let js = "window.__tsumigeyaTouch && window.__tsumigeyaTouch.keyUp('\(key)', '\(code)', \(keyCode));"
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    func toggleAssistPanel() {
        let js = "window.__tsumigeyaTouch && window.__tsumigeyaTouch.toggleAssist();"
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    func reload() {
        webView?.reload()
    }

    func flushWasmSaves() {
        webView?.evaluateJavaScript("window.__tsumigeyaFlushWasmSaves && window.__tsumigeyaFlushWasmSaves();", completionHandler: nil)
    }

    func applyDisplay(mode: String, scale: Double) {
        let js = "window.__tsumigeyaTouch && window.__tsumigeyaTouch.applyDisplay('\(mode)', \(scale));"
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }
}
