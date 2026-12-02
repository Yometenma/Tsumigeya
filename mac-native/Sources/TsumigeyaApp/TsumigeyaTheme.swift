import SwiftUI
import AppKit

extension Color {
    /// 动态外观颜色工具：浅色保持原生清爽，深色采用纯中性黑曜石 / 石墨灰阶，不偏蓝。
    private static func dynamic(dark: NSColor, light: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    /// 通用强调色（焦点框、图标、悬停高光）：深色亮钛银，浅色沉稳炭黑。
    static let tsumigeyaAccent = dynamic(
        dark: NSColor(white: 0.86, alpha: 1.0),
        light: NSColor(white: 0.16, alpha: 1.0)
    )
    static let tsumigeyaAccentSoft = dynamic(
        dark: NSColor(white: 0.56, alpha: 1.0),
        light: NSColor(white: 0.42, alpha: 1.0)
    )

    /// 供系统 `.tint(...)` 与 `.borderedProminent` 使用的克制深石墨底色（确保白字高对比）。
    static let tsumigeyaControlTint = dynamic(
        dark: NSColor(white: 0.28, alpha: 1.0),
        light: NSColor(white: 0.16, alpha: 1.0)
    )

    /// 交互链接与强调前景（社团名、激活导航图标、库中数量等）：纯中性高对比。
    static let tsumigeyaLink = dynamic(
        dark: NSColor(white: 0.92, alpha: 1.0),
        light: NSColor(white: 0.16, alpha: 1.0)
    )

    /// 极克制的次要状态提示色（缺失运行时微点等）：中性灰银，不抢画面。
    static let tsumigeyaCaution = dynamic(
        dark: NSColor(white: 0.56, alpha: 1.0),
        light: NSColor(white: 0.48, alpha: 1.0)
    )

    /// 主操作按钮（开始游戏 / 添加游戏）：深色纯白钛金底+深黑字，浅色纯黑曜石底+纯白字。
    static let tsumigeyaPrimaryFill = dynamic(
        dark: NSColor(white: 0.94, alpha: 1.0),
        light: NSColor(white: 0.12, alpha: 1.0)
    )
    static let tsumigeyaPrimaryLabel = dynamic(
        dark: NSColor(white: 0.07, alpha: 1.0),
        light: NSColor(white: 0.98, alpha: 1.0)
    )

    /// 次级强调按钮（安装引擎等）：阳极氧化石墨底+细棱边+高对比文字，替代橙色按钮。
    static let tsumigeyaSecondaryFill = dynamic(
        dark: NSColor(white: 0.19, alpha: 1.0),
        light: NSColor(white: 0.91, alpha: 1.0)
    )
    static let tsumigeyaSecondaryLabel = dynamic(
        dark: NSColor(white: 0.94, alpha: 1.0),
        light: NSColor(white: 0.12, alpha: 1.0)
    )
    static let tsumigeyaSecondaryBorder = dynamic(
        dark: NSColor(white: 1.0, alpha: 0.17),
        light: NSColor(white: 0.0, alpha: 0.12)
    )

    /// 层级 0：侧边栏底色（深色纯正深黑 #101010，零蓝偏）。
    static let tsumigeyaSidebar = dynamic(
        dark: NSColor(white: 0.063, alpha: 1.0),
        light: .controlBackgroundColor
    )

    /// 层级 1：主画布底色（哑光黑曜石 #161616）。
    static let tsumigeyaCanvas = dynamic(
        dark: NSColor(white: 0.086, alpha: 1.0),
        light: .windowBackgroundColor
    )

    /// 顶栏底色（#141414）。
    static let tsumigeyaTopBar = dynamic(
        dark: NSColor(white: 0.078, alpha: 0.98),
        light: .windowBackgroundColor
    )

    /// 层级 2：卡片与信息面板底色（纯净深石墨 #1D1D1D）。
    static let tsumigeyaCard = dynamic(
        dark: NSColor(white: 0.114, alpha: 1.0),
        light: .controlBackgroundColor
    )

    /// 层级 2.5：内嵌表面、胶囊与输入框底色（#222222）。
    static let tsumigeyaSurface = dynamic(
        dark: NSColor(white: 0.133, alpha: 1.0),
        light: .controlBackgroundColor
    )

    /// 细描边与分隔线。
    static let tsumigeyaBorder = dynamic(
        dark: NSColor(white: 1.0, alpha: 0.085),
        light: NSColor(white: 0.0, alpha: 0.08)
    )

    /// 卡片顶部受光边缘高光（纯白细棱线，阳极氧化金属质感）。
    static let tsumigeyaSpecularTop = dynamic(
        dark: NSColor(white: 1.0, alpha: 0.13),
        light: NSColor(white: 0.0, alpha: 0.05)
    )

    static let tsumigeyaSpecularBottom = dynamic(
        dark: NSColor(white: 1.0, alpha: 0.03),
        light: NSColor(white: 0.0, alpha: 0.09)
    )

    static var tsumigeyaCardStroke: LinearGradient {
        LinearGradient(
            colors: [.tsumigeyaSpecularTop, .tsumigeyaSpecularBottom],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// 自动换行的流式布局：用于详情页可点击标签胶囊与分类标签条。
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        var widest: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if rowWidth > 0 && rowWidth + spacing + size.width > maxWidth {
                widest = max(widest, rowWidth)
                totalHeight += rowHeight + lineSpacing
                rowWidth = size.width
                rowHeight = size.height
            } else {
                rowWidth = rowWidth == 0 ? size.width : rowWidth + spacing + size.width
                rowHeight = max(rowHeight, size.height)
            }
        }
        widest = max(widest, rowWidth)
        totalHeight += rowHeight
        return CGSize(width: proposal.width ?? widest, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
