import AppKit
import SwiftUI
import TsumigeyaCore

struct WorkRemoteImage: View {
    let address: String?
    var external = false
    var maxPixelSize = 2048

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary)
            if let url = (external ? address.flatMap(MetadataNetwork.publicURL) : address.flatMap(DLsiteParser.normalizeCoverUrl).flatMap(URL.init(string:))) {
                CachedRemoteImage(url: url, external: external, maxPixelSize: maxPixelSize).id(url)
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
            }
        }
        .clipped()
    }
}

/// 作品信息里保存的抓取时间（ISO 8601）转成当前界面 locale 的可读日期。
/// 解析失败时回退原字符串：旧数据或手改过的值宁可原样显示，也不要显示成空白。
enum MetadataTimestamp {
    static func display(_ raw: String, locale: Locale) -> String {
        guard !raw.isEmpty else { return raw }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = parser.date(from: raw)
        if date == nil {
            parser.formatOptions = [.withInternetDateTime]
            date = parser.date(from: raw)
        }
        guard let date else { return raw }
        return date.formatted(
            Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale))
    }
}

struct DLsiteWorkInfo: View {
    let work: DlsiteWork
    var onSelectTag: ((String) -> Void)? = nil
    var onSelectCircle: ((String) -> Void)? = nil
    /// 在详情页 Hero 里已经展示过标题、社团与标签时，可隐藏重复区块避免信息重复。
    var compactHeader = false

    @State private var selectedImageIndex: Int?
    @State private var descriptionExpanded = false
    @Environment(\.locale) private var locale

    private var isLongDescription: Bool {
        guard let desc = work.description else { return false }
        return desc.count > 420 || desc.components(separatedBy: .newlines).count > 12
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !compactHeader, let title = work.title {
                Text(title).font(.headline).textSelection(.enabled)
            }

            if let description = work.description, !description.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("作品介绍"))
                        .font(.system(size: 14, weight: .semibold))
                    Text(description)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineSpacing(4)
                        .lineLimit(descriptionExpanded || !isLongDescription ? nil : 12)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel(L("作品介绍正文"))
                    if isLongDescription {
                        Button(descriptionExpanded ? L("收起简介") : L("展开全部简介")) {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                descriptionExpanded.toggle()
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.tsumigeyaLink)
                    }
                }
            }

            if !work.sampleImageURLs.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(L("预览截图"))
                            .font(.system(size: 14, weight: .semibold))
                        Text("\(work.sampleImageURLs.count)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    ScrollView(.horizontal) {
                        HStack(spacing: 12) {
                            ForEach(Array(work.sampleImageURLs.enumerated()), id: \.offset) { index, address in
                                Button {
                                    selectedImageIndex = index
                                } label: {
                                    WorkRemoteImage(address: address, external: work.isExternal, maxPixelSize: 420)
                                        .frame(width: 200, height: 150)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .strokeBorder(Color.tsumigeyaBorder)
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L("放大预览截图"))
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .scrollIndicators(.automatic)
                }
            }

            if !work.tags.isEmpty && !compactHeader {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("题材标签")).font(.system(size: 14, weight: .semibold))
                    tagChips
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text(L("详细信息"))
                    .font(.system(size: 14, weight: .semibold))
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                    if let circle = work.circle, !circle.isEmpty {
                        GridRow {
                            Text(work.isExternal ? L("开发商／发行商") : L("社团"))
                                .foregroundStyle(.secondary)
                            if let onSelectCircle {
                                Button(circle) { onSelectCircle(circle) }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Color.tsumigeyaLink)
                                    .help(L("按社团筛选游戏库"))
                            } else {
                                Text(circle).textSelection(.enabled)
                            }
                        }
                    }
                    row(L("资料来源"), work.sourceLabel)
                    row(L("页面／整理语言"), work.metadataLanguage.flatMap(MetadataLanguage.init(rawValue:))?.name ?? L("未标明"))
                    row(L("发售日期"), work.releaseDate)
                    row(L("系列"), work.series)
                    row(L("作品类型"), work.workType.map(typeName))
                    row(L("语言"), work.languages.isEmpty ? nil : work.languages.map(languageName).joined(separator: "、"))
                    row(L("制作"), work.creators.isEmpty ? nil : work.creators.joined(separator: "、"))
                    row(L("配音"), work.voiceActors.isEmpty ? nil : work.voiceActors.joined(separator: "、"))
                    row(L("原版支持系统"), work.supportedSystems)
                }
                .font(.callout)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
            }

            if !work.tags.isEmpty && compactHeader {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("题材标签")).font(.system(size: 14, weight: .semibold))
                    tagChips
                }
            }

            HStack(spacing: 12) {
                if !work.rj.isEmpty {
                    Text(work.rj).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                if let address = work.pageURL, let url = URL(string: address) {
                    Link(L("查看作品页"), destination: url).font(.caption)
                }
                Spacer()
                Text(String(format: L("信息获取时间：%@"), fetchTimeText(work.fetchedAt)))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            if !work.isExternal {
                Text(L("页面语言不等于游戏语言；未翻译的字段可能保留原文。"))
                    .font(.caption2).foregroundStyle(.secondary)
            }

            if !work.fieldEvidence.isEmpty {
                DisclosureGroup(L("核对资料来源引文")) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(work.fieldEvidence.keys.sorted(), id: \.self) { key in
                            Text(work.fieldEvidence[key] ?? "").font(.caption).textSelection(.enabled)
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { selectedImageIndex != nil },
            set: { if !$0 { selectedImageIndex = nil } }
        )) {
            if let index = selectedImageIndex, work.sampleImageURLs.indices.contains(index) {
                ScreenshotLightboxView(
                    urls: work.sampleImageURLs,
                    external: work.isExternal,
                    index: Binding(
                        get: { selectedImageIndex ?? 0 },
                        set: { selectedImageIndex = $0 }
                    ),
                    onClose: { selectedImageIndex = nil }
                )
            }
        }
        .onChange(of: work.identity) { _, _ in
            selectedImageIndex = nil
            descriptionExpanded = false
        }
    }

    @ViewBuilder
    private var tagChips: some View {
        FlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(work.tags, id: \.self) { tag in
                if let onSelectTag {
                    Button {
                        onSelectTag(tag)
                    } label: {
                        Text(tag)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.tsumigeyaSurface, in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
                    }
                    .buttonStyle(.plain)
                    .help(L("按此标签筛选游戏库"))
                } else {
                    Text(tag)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.tsumigeyaSurface, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
                }
            }
        }
    }

    @ViewBuilder private func row(_ title: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            GridRow {
                Text(title).foregroundStyle(.secondary)
                Text(value).textSelection(.enabled)
            }
        }
    }

    private func typeName(_ code: String) -> String {
        if let normalized = GameWorkType.code(code), let name = GameWorkType.names[normalized] { return name }
        return code == "SOU" ? L("音声作品") : code
    }

    private func fetchTimeText(_ raw: String) -> String {
        MetadataTimestamp.display(raw, locale: locale)
    }

    private func languageName(_ code: String) -> String {
        ["JPN": L("日语"), "ENG": L("英语"), "CHI_HANS": L("简体中文"), "CHI_HANT": L("繁体中文"),
         "CHI": L("中文"), "KO_KR": L("韩语"), "SPA": L("西班牙语"), "GER": L("德语"), "FRE": L("法语")][code] ?? code
    }
}

/// 预览截图放大浏览器：支持按钮与键盘左右方向键翻页，并显示当前页码。
private struct ScreenshotLightboxView: View {
    let urls: [String]
    let external: Bool
    @Binding var index: Int
    let onClose: () -> Void

    private var canPrev: Bool { index > 0 }
    private var canNext: Bool { index + 1 < urls.count }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("\(index + 1) / \(urls.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("关闭"), action: onClose)
                    .keyboardShortcut(.cancelAction)
            }

            WorkRemoteImage(address: urls[safe: index], external: external)
                .frame(minWidth: 680, minHeight: 480)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            if urls.count > 1 {
                HStack(spacing: 16) {
                    Button {
                        if canPrev { index -= 1 }
                    } label: {
                        Label(L("上一张"), systemImage: "chevron.left")
                    }
                    .disabled(!canPrev)
                    .keyboardShortcut(.leftArrow, modifiers: [])

                    Spacer()

                    Button {
                        if canNext { index += 1 }
                    } label: {
                        Label(L("下一张"), systemImage: "chevron.right")
                    }
                    .disabled(!canNext)
                    .keyboardShortcut(.rightArrow, modifiers: [])
                }
            }
        }
        .padding(20)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
