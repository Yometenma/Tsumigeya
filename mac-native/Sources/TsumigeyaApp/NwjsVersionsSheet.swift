// NW.js 多版本安装弹窗：保留已装版本并允许追加其它兼容版本。
// 如实区分「已装」与「未在 macOS 26 上验证窗口」，帮助玩家避免盲目下载。
import SwiftUI
import TsumigeyaCore

struct NwjsVersionsSheet: View {
    @Environment(AppStore.self) private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var installed: [String] = []

    private var isInstallingAny: Bool {
        store.engineProgress["nwjs"] != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
                    .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

                VStack(alignment: .leading, spacing: 2) {
                    Text(L("安装其它 NW.js 版本"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(L("安装后可在游戏「启动配置」中随时切换版本。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.tsumigeyaTopBar)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(spacing: 0) {
                        ForEach(Array(EngineDependencies.nwjsRuntimeChoices.enumerated()), id: \.element.version) { idx, choice in
                            if idx > 0 { Divider().padding(.leading, 14) }
                            row(for: choice)
                        }
                    }
                    .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))

                    if let error = store.engineErrors["nwjs"] {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.orange.opacity(0.22)))
                    }
                }
                .padding(18)
            }

            Divider()

            HStack {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text(L("完成"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.tsumigeyaPrimaryLabel)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .background(Color.tsumigeyaPrimaryFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 500, height: 390)
        .background(Color.tsumigeyaCanvas)
        .task {
            installed = NwjsVersion.availableVersions(dataDir: store.dataDir)
        }
        .onChange(of: isInstallingAny) { _, installing in
            if !installing {
                installed = NwjsVersion.availableVersions(dataDir: store.dataDir)
            }
        }
    }

    @ViewBuilder
    private func row(for choice: EngineDependencies.NwjsRuntimeChoice) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(choice.version)
                    .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                HStack(spacing: 8) {
                    Text(L("Apple 芯片原生"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if !choice.verified {
                        Text(L("未在 macOS 26 上验证窗口"))
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
            }

            Spacer()

            if installed.contains(choice.version) {
                HStack(spacing: 5) {
                    Circle().fill(Color.green).frame(width: 6, height: 6)
                    Text(L("已装"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.green.opacity(0.12), in: Capsule())
            } else if isInstallingAny {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(L("安装中…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Button(L("安装")) {
                    store.installNwjsVersion(choice.version)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}
