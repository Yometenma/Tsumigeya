import SwiftUI

enum IOSTheme {
    static let accent = Color("AccentColor")
    static let cardCornerRadius: CGFloat = 14
    static let coverAspectRatio: CGFloat = 4.0 / 3.0

    static let pageBackground = Color(.systemGroupedBackground)
    static let cardBackground = Color(.secondarySystemGroupedBackground)
    static let subtleFill = Color(.tertiarySystemFill)
    static let borderColor = Color(.separator).opacity(0.35)
}

struct IOSStatusBadge: View {
    enum Tone {
        case ready
        case downloadable
        case neutral
        case unsupported

        var foreground: Color {
            switch self {
            case .ready: return .green
            case .downloadable: return IOSTheme.accent
            case .neutral: return .secondary
            case .unsupported: return .secondary
            }
        }

        var background: Color {
            switch self {
            case .ready: return .green.opacity(0.14)
            case .downloadable: return IOSTheme.accent.opacity(0.14)
            case .neutral: return Color(.tertiarySystemFill)
            case .unsupported: return Color(.tertiarySystemFill)
            }
        }
    }

    let text: String
    let icon: String
    let tone: Tone

    var body: some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tone.foreground)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(tone.background, in: Capsule())
            .fixedSize(horizontal: true, vertical: true)
    }
}

struct IOSFlowLayout: Layout {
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
