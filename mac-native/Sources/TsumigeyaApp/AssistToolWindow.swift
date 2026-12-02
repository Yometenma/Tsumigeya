import SwiftUI
import TsumigeyaCore

/// 独立「翻译与辅助」工具窗的参数载荷，支持边玩游戏边停靠在游戏窗口旁。
struct AssistWindowTarget: Codable, Hashable {
    enum Mode: String, Codable, Hashable, CaseIterable, Identifiable {
        case translation
        case assistance
        var id: String { rawValue }
    }

    let gameID: String
    var initialMode: Mode = .translation
}

struct AssistToolWindow: View {
    static let windowID = "assist-tool"

    let target: AssistWindowTarget
    @Environment(AppStore.self) private var store: AppStore
    @State private var mode: AssistWindowTarget.Mode

    init(target: AssistWindowTarget) {
        self.target = target
        _mode = State(initialValue: target.initialMode)
    }

    var body: some View {
        Group {
            if let game = store.game(id: target.gameID) {
                VStack(spacing: 0) {
                    header(for: game)
                    Divider()
                    ScrollView {
                        GameAssistanceView(
                            game: game,
                            mode: mode == .translation ? .translation : .assistance
                        )
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                ContentUnavailableView(
                    L("游戏已不存在"),
                    systemImage: "exclamationmark.triangle",
                    description: Text(L("该游戏可能已被移除或游戏库尚未加载。"))
                )
            }
        }
        .frame(minWidth: 480, minHeight: 560)
        .background(Color.tsumigeyaCanvas)
        .tint(Color.tsumigeyaControlTint)
    }

    private func header(for game: GameRecord) -> some View {
        let title = store.displayTitle(for: game)
        let isRunning = store.runningGames[game.id] != nil
        let isOffline = OfflineTarget.supports(game.gameEngine)

        return HStack(spacing: 12) {
            GameArtwork(
                source: ArtworkSource(
                    url: store.artworkURL(for: game, preferPreview: false),
                    external: store.meta(for: game.id)?.work.isExternal == true,
                    title: title
                ),
                isBlurred: store.isCoverBlurEnabled
            )
            .frame(width: 48, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Circle()
                        .fill(isRunning ? Color.green : Color.secondary.opacity(0.35))
                        .frame(width: 6, height: 6)
                    Text(isRunning ? L("正在游玩") : (EngineRegistry.find(folder: game.gameEngine)?.name ?? game.gameEngine))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            if !isOffline {
                Picker(L("工具模式"), selection: $mode) {
                    Text(L("翻译")).tag(AssistWindowTarget.Mode.translation)
                    Text(L("辅助")).tag(AssistWindowTarget.Mode.assistance)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 156)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }
}
