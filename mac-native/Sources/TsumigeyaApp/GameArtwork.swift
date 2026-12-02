import SwiftUI
import TsumigeyaCore

/// 一张作品图要画什么：地址、缓存域、无障碍文案。
///
/// ⚠️ 单独抽出来的原因是 `Equatable`：侧边栏每行都要比较它来决定要不要重绘，
///    而 `GameArtwork` 自己读 `AppStore` 时「这一行画什么」无法被比较
///    （`@EnvironmentObject` 一变，所有行都算「变了」）。
struct ArtworkSource: Equatable {
    var url: URL?
    var external = false
    var title = ""
}

/// 只展示 DLsite 资料中的封面或预览图；不从游戏目录猜测图片，避免把素材误当作品图。
struct GameArtwork: View {
    let source: ArtworkSource
    var contentMode: ContentMode = .fit
    var preferPreview = false

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                placeholder
                if let url = source.url {
                    CachedRemoteImage(url: url, contentMode: contentMode, external: source.external, retryLabel: L("重试封面"), maxPixelSize: preferPreview ? 2048 : 96).id(url)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .accessibilityLabel(String(format: L("%@的封面"), source.title))
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(
                colors: [Color.tsumigeyaAccent.opacity(0.22), Color.tsumigeyaAccentSoft.opacity(0.08)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "gamecontroller")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary.opacity(0.5))
        }
    }
}
