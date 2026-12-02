import SwiftUI
import TsumigeyaCore

/// 一张作品图要画什么：地址、缓存域、无障碍文案。单独抽出来是为了 `Equatable`：书架卡片与列表行
/// 比较它决定是否重绘，而直接读 `AppStore` 时「这一项画什么」无法比较。
struct ArtworkSource: Equatable {
    var url: URL?
    var external = false
    var title = ""
}

/// 只展示 DLsite 资料中的封面或预览图；不从游戏目录猜测图片，避免把素材误当作品图。
struct GameArtwork: View {
    let source: ArtworkSource
    var contentMode: ContentMode = .fill
    var preferPreview = false
    var isBlurred = false
    var showBlurBadge = false

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                placeholder(for: geometry.size)
                if let url = source.url {
                    CachedRemoteImage(
                        url: url,
                        contentMode: contentMode,
                        external: source.external,
                        retryLabel: L("重试封面"),
                        maxPixelSize: preferPreview ? 2048 : (geometry.size.width > 140 ? 640 : 128)
                    )
                    .id(url)
                    .blur(radius: isBlurred ? 20 : 0)
                    .scaleEffect(isBlurred ? 1.08 : 1.0)
                }
                if isBlurred && showBlurBadge && source.url != nil {
                    Image(systemName: "eye.slash.fill")
                        .font(.system(size: min(20, max(12, geometry.size.width * 0.1))))
                        .foregroundStyle(.white.opacity(0.88))
                        .padding(8)
                        .background(.ultraThinMaterial, in: Circle())
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .accessibilityLabel(String(format: L("%@的封面"), source.title))
    }

    private func placeholder(for size: CGSize) -> some View {
        let iconSize = min(26, max(13, size.width * 0.13))
        let ringSize = iconSize * 2.15
        return ZStack {
            LinearGradient(
                colors: [
                    Color.tsumigeyaSurface,
                    Color.tsumigeyaCard,
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [Color.primary.opacity(0.055), .clear],
                center: .topTrailing,
                startRadius: 8,
                endRadius: max(80, size.width * 0.9)
            )
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(Color.primary.opacity(0.045))
                        .frame(width: ringSize, height: ringSize)
                        .overlay(Circle().strokeBorder(Color.tsumigeyaBorder, lineWidth: 1))
                    Image(systemName: "gamecontroller")
                        .font(.system(size: iconSize, weight: .light))
                        .foregroundStyle(.secondary.opacity(0.75))
                }
                if size.width >= 150 && !source.title.isEmpty {
                    Text(source.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary.opacity(0.78))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                }
            }
        }
    }
}
