import AppKit
import SwiftUI
import TsumigeyaCore

struct WorkRemoteImage: View {
    let address: String?
    var external = false
    var maxPixelSize = 2048

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7).fill(.quaternary)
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

/// 长正文使用 AppKit 原生文本布局，避免 SwiftUI 在详情切换时反复执行昂贵的最优换行计算。
private struct LongDescriptionView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.drawsBackground = false
        textView.textColor = .secondaryLabelColor
        textView.font = .systemFont(ofSize: NSFont.systemFontSize)
        textView.textContainerInset = NSSize(width: 0, height: 6)
        textView.textContainer?.lineFragmentPadding = 0
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.string = text
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView, textView.string != text else { return }
        textView.string = text
        textView.scrollToBeginningOfDocument(nil)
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
    @State private var selectedImage: String?
    /// 界面 locale：时间按当前界面语言格式化，而不是跟随系统。
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title = work.title { Text(title).font(.headline).textSelection(.enabled) }
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                row(work.isExternal ? L("开发商／发行商") : L("社团"), work.circle)
                row(L("资料来源"), work.sourceLabel)
                row(L("页面／整理语言"), work.metadataLanguage.flatMap(MetadataLanguage.init(rawValue:))?.name ?? L("未标明"))
                row(L("发售日期"), work.releaseDate)
                row(L("系列"), work.series)
                row(L("作品类型"), work.workType.map(typeName))
                row(L("语言"), work.languages.isEmpty ? nil : work.languages.map(languageName).joined(separator: "、"))
                row(L("制作"), work.creators.isEmpty ? nil : work.creators.joined(separator: "、"))
                row(L("配音"), work.voiceActors.isEmpty ? nil : work.voiceActors.joined(separator: "、"))
                row(L("原版支持系统"), work.supportedSystems)
            }.font(.callout)
            if !work.tags.isEmpty {
                Text(L("题材标签")).font(.subheadline.weight(.medium))
                Text(work.tags.joined(separator: " · "))
                    .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let description = work.description, !description.isEmpty {
                Text(L("作品介绍")).font(.subheadline.weight(.medium))
                LongDescriptionView(text: description)
                    .frame(maxWidth: .infinity, minHeight: 180, idealHeight: 300, maxHeight: 360)
                    .accessibilityLabel(L("作品介绍正文"))
            }
            if !work.sampleImageURLs.isEmpty {
                Text(L("预览截图")).font(.subheadline.weight(.medium))
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(work.sampleImageURLs, id: \.self) { address in
                            Button { selectedImage = address } label: {
                                WorkRemoteImage(address: address, external: work.isExternal, maxPixelSize: 360).frame(width: 180, height: 126)
                            }.buttonStyle(.plain).accessibilityLabel(L("放大预览截图"))
                        }
                    }
                }
            }
            HStack {
                if !work.rj.isEmpty { Text(work.rj).font(.caption.monospaced()).foregroundStyle(.secondary) }
                if let address = work.pageURL, let url = URL(string: address) {
                    Link(L("查看作品页"), destination: url).font(.caption)
                }
                Spacer()
            }
            if !work.isExternal {
                Text(L("页面语言不等于游戏语言；未翻译的字段可能保留原文。"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if !work.fieldEvidence.isEmpty {
                DisclosureGroup(L("核对资料来源引文")) {
                    ForEach(work.fieldEvidence.keys.sorted(), id: \.self) { key in
                        Text(work.fieldEvidence[key] ?? "").font(.caption).textSelection(.enabled)
                    }
                }
            }
            Text(String(format: L("信息获取时间：%@"), fetchTimeText(work.fetchedAt)))
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .sheet(isPresented: Binding(get: { selectedImage != nil }, set: { if !$0 { selectedImage = nil } })) {
            VStack(spacing: 12) {
                WorkRemoteImage(address: selectedImage, external: work.isExternal).frame(minWidth: 640, minHeight: 440)
                Button(L("关闭")) { selectedImage = nil }.keyboardShortcut(.cancelAction)
            }.padding(20)
        }
        .onChange(of: work.identity) { _, _ in selectedImage = nil }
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

    /// 抓取时间存的是 ISO 8601（`DLsiteService` 写入），直接显示会是一串 `2026-11-30T12:34:56Z`。
    private func fetchTimeText(_ raw: String) -> String {
        MetadataTimestamp.display(raw, locale: locale)
    }

    private func languageName(_ code: String) -> String {
        ["JPN": L("日语"), "ENG": L("英语"), "CHI_HANS": L("简体中文"), "CHI_HANT": L("繁体中文"),
         "CHI": L("中文"), "KO_KR": L("韩语"), "SPA": L("西班牙语"), "GER": L("德语"), "FRE": L("法语")][code] ?? code
    }
}
