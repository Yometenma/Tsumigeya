import SwiftUI
import TsumigeyaCore

struct DLsiteSearchResults: View {
    let hits: [DLsiteSearch.Hit]
    let onSelect: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(String(format: L("找到 %@ 个候选，请核对作品和版本"), "\(hits.count)"))
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button(L("清除结果"), action: onCancel).controlSize(.small)
            }
            ForEach(hits) { hit in
                SearchHitCard(hit: hit, onSelect: { onSelect(hit.rj) })
            }
        }
    }
}

private struct SearchHitCard: View {
    let hit: DLsiteSearch.Hit
    let onSelect: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            WorkRemoteImage(address: hit.coverUrl)
                .frame(width: 96, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(hit.title)
                    .font(.callout.weight(.medium))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let circle = hit.circle {
                    Text(circle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Text(hit.rj).font(.caption.monospaced()).foregroundStyle(.secondary)
                    if let url = URL(string: DLsiteService.pageURL(category: hit.category, rj: hit.rj)) {
                        Link(L("作品页"), destination: url).font(.caption)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)

            Button(L("预览"), action: onSelect)
                .controlSize(.small)
                .fixedSize()
        }
        .padding(10)
        .background(
            isHovered ? Color.tsumigeyaAccent.opacity(0.10) : Color.tsumigeyaSurface,
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isHovered ? Color.tsumigeyaAccent.opacity(0.45) : Color.tsumigeyaBorder)
        )
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onTapGesture(perform: onSelect)
        .onHover { isHovered = $0 }
    }
}
