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
                        withAnimation(.easeInOut(duration: 0.18)) { showDPad = true }
                    } label: {
                        Image(systemName: "dpad.fill")
                            .font(.title3)
                            .foregroundStyle(.white)
                            .padding(12)
                            .background(Color.black.opacity(0.58), in: Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1))
                            .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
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
                    withAnimation(.easeInOut(duration: 0.18)) { showDPad = false }
                } label: {
                    Image(systemName: "minus")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 40, height: 40)
                        .background(Color.black.opacity(0.42), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.2), lineWidth: 1))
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
                    Label(L("快进"), systemImage: "forward.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            fastForwardLocked ? IOSTheme.accent.opacity(0.9) : Color.black.opacity(0.58),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(.white.opacity(fastForwardLocked ? 0.55 : 0.28), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                }

                holdLabeledButton(title: L("取消"), key: "Escape", code: "Escape", keyCode: 27, size: 56, emphasize: false)
                holdLabeledButton(title: L("确认"), key: "Enter", code: "Enter", keyCode: 13, size: 62, emphasize: true)
            }
        }
    }

    private func holdKeyButton(symbol: String, key: String, code: String, keyCode: Int) -> some View {
        HoldKeyView(key: key, code: code, keyCode: keyCode, webViewBox: webViewBox) { pressed in
            Image(systemName: symbol)
                .font(.headline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(
                    (pressed ? IOSTheme.accent : Color.black).opacity(pressed ? 0.88 : 0.56),
                    in: Circle()
                )
                .overlay(Circle().strokeBorder(.white.opacity(pressed ? 0.55 : 0.28), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
        }
    }

    private func holdLabeledButton(
        title: String,
        key: String,
        code: String,
        keyCode: Int,
        size: CGFloat,
        emphasize: Bool
    ) -> some View {
        HoldKeyView(key: key, code: code, keyCode: keyCode, webViewBox: webViewBox) { pressed in
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(
                    (pressed ? IOSTheme.accent : Color.black).opacity(pressed ? 0.9 : 0.6),
                    in: Circle()
                )
                .overlay(
                    Circle().strokeBorder(
                        emphasize ? IOSTheme.accent.opacity(0.85) : .white.opacity(0.32),
                        lineWidth: emphasize ? 1.5 : 1
                    )
                )
                .shadow(color: .black.opacity(0.4), radius: 5, y: 2)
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
