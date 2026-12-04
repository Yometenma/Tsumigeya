import SwiftUI
import TsumigeyaCore

struct DLsiteSearchResults: View {
    let hits: [DLsiteSearch.Hit]
    var selectedRJ: String? = nil
    let onSelect: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(format: L("找到 %@ 个候选，点击预览后确认"), "\(hits.count)"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("清除结果"), action: onCancel)
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Color.tsumigeyaLink)
            }
            ForEach(hits) { hit in
                SearchHitCard(
                    hit: hit,
                    isSelected: selectedRJ == hit.rj,
                    onSelect: { onSelect(hit.rj) }
                )
            }
        }
    }
}

private struct SearchHitCard: View {
    let hit: DLsiteSearch.Hit
    let isSelected: Bool
    let onSelect: () -> Void
    @State private var isHovered = false

    private var categoryLabel: String {
        switch hit.category {
        case "home": return L("全年龄")
        case "pro": return L("商业")
        default: return "R18"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            WorkRemoteImage(address: hit.coverUrl, maxPixelSize: 240)
                .frame(width: 84, height: 63)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(hit.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let circle = hit.circle {
                    Text(circle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text(hit.rj)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    Text(categoryLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.tsumigeyaCard, in: Capsule())
                    if let url = URL(string: DLsiteService.pageURL(category: hit.category, rj: hit.rj)) {
                        Link(L("作品页"), destination: url)
                            .font(.caption2)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
        }
        .padding(9)
        .background(
            isSelected
                ? Color.tsumigeyaAccent.opacity(0.14)
                : (isHovered ? Color.tsumigeyaAccent.opacity(0.07) : Color.tsumigeyaSurface),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? Color.tsumigeyaAccent.opacity(0.75)
                        : (isHovered ? Color.tsumigeyaAccent.opacity(0.4) : Color.tsumigeyaBorder),
                    lineWidth: isSelected ? 1.5 : 1
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onTapGesture(perform: onSelect)
        .onHover { isHovered = $0 }
    }
}
