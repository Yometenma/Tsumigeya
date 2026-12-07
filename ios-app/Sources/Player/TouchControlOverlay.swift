import SwiftUI

struct TouchControlOverlay: View {
    let webViewBox: WebViewControllerBox
    @State private var showDPad = true
    @State private var fastForwardLocked = false

    var body: some View {
        VStack {
            Spacer()
            HStack(alignment: .bottom) {
                if showDPad {
                    dPadView
                } else {
                    Button {
                        withAnimation { showDPad = true }
                    } label: {
                        Image(systemName: "dpad.fill")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.75))
                            .padding(12)
                            .background(.black.opacity(0.35), in: Circle())
                    }
                }

                Spacer()

                actionButtonsView
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 22)
        }
    }

    private var dPadView: some View {
        VStack(spacing: 4) {
            holdKeyButton(symbol: "chevron.up", key: "ArrowUp", code: "ArrowUp", keyCode: 38)
            HStack(spacing: 4) {
                holdKeyButton(symbol: "chevron.left", key: "ArrowLeft", code: "ArrowLeft", keyCode: 37)
                Button {
                    withAnimation { showDPad = false }
                } label: {
                    Image(systemName: "minus")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.25), in: Circle())
                }
                holdKeyButton(symbol: "chevron.right", key: "ArrowRight", code: "ArrowRight", keyCode: 39)
            }
            holdKeyButton(symbol: "chevron.down", key: "ArrowDown", code: "ArrowDown", keyCode: 40)
        }
    }

    private var actionButtonsView: some View {
        VStack(alignment: .trailing, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    fastForwardLocked.toggle()
                    if fastForwardLocked {
                        webViewBox.sendKeyDown("Control", code: "ControlLeft", keyCode: 17)
                    } else {
                        webViewBox.sendKeyUp("Control", code: "ControlLeft", keyCode: 17)
                    }
                } label: {
                    Text(L("快进"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(fastForwardLocked ? IOSTheme.accent.opacity(0.85) : Color.black.opacity(0.4), in: Capsule())
                }

                holdLabeledButton(title: L("取消"), key: "Escape", code: "Escape", keyCode: 27, size: 54)
                holdLabeledButton(title: L("确认"), key: "Enter", code: "Enter", keyCode: 13, size: 60)
            }
        }
    }

    private func holdKeyButton(symbol: String, key: String, code: String, keyCode: Int) -> some View {
        HoldKeyView(key: key, code: code, keyCode: keyCode, webViewBox: webViewBox) { pressed in
            Image(systemName: symbol)
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background((pressed ? IOSTheme.accent : Color.black).opacity(pressed ? 0.75 : 0.38), in: Circle())
        }
    }

    private func holdLabeledButton(title: String, key: String, code: String, keyCode: Int, size: CGFloat) -> some View {
        HoldKeyView(key: key, code: code, keyCode: keyCode, webViewBox: webViewBox) { pressed in
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background((pressed ? IOSTheme.accent : Color.black).opacity(pressed ? 0.8 : 0.42), in: Circle())
                .overlay(Circle().stroke(.white.opacity(0.25), lineWidth: 1))
        }
    }
}

private struct HoldKeyView<Content: View>: View {
    let key: String
    let code: String
    let keyCode: Int
    let webViewBox: WebViewControllerBox
    @ViewBuilder let content: (Bool) -> Content

    @State private var isPressed = false

    var body: some View {
        content(isPressed)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !isPressed {
                            isPressed = true
                            webViewBox.sendKeyDown(key, code: code, keyCode: keyCode)
                        }
                    }
                    .onEnded { _ in
                        if isPressed {
                            isPressed = false
                            webViewBox.sendKeyUp(key, code: code, keyCode: keyCode)
                        }
                    }
            )
    }
}
