// 作品信息草稿编辑卡片：将封面、标题、社团、简介及拓展字段卡片化呈现，
// 手改字段自动记录到 editedFields，确保后续刷新作品资料时不被覆盖。
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import TsumigeyaCore

struct GameEditMetadataSection: View {
    let gameId: String
    let dataDir: String
    @Binding var metaDraft: GameDlsiteMeta?
    @Binding var metaListText: [String: String]
    /// 保存基线：输入回到原值时靠它判断手改标记是否撤销。
    let baselineMeta: GameDlsiteMeta?
    @State private var coverError: String?
    @State private var showMoreFields = false

    var body: some View {
        SettingsCard(
            title: L("作品信息"),
            subtitle: L("手改内容在刷新资料时不会覆盖"),
            icon: "doc.richtext"
        ) {
            if let meta = metaDraft {
                metaEditFields(meta)
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                    Text(L("还没有作品信息。可先在详情页查找并关联作品（支持 DLsite / Steam / VNDB / itch.io），或使用批量补全。"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
            }
        }
    }

    // MARK: - 元数据字段

    @ViewBuilder
    private func metaEditFields(_ meta: GameDlsiteMeta) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // 封面与基础标识行
            HStack(alignment: .center, spacing: 14) {
                WorkRemoteImage(
                    address: meta.work.coverUrl,
                    external: meta.work.isExternal,
                    maxPixelSize: 280,
                    localDataDir: dataDir
                )
                .frame(width: 96, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

                VStack(alignment: .leading, spacing: 6) {
                    Text(L("作品封面"))
                        .font(.system(size: 13, weight: .semibold))
                    HStack(spacing: 8) {
                        Button {
                            pickLocalCover()
                        } label: {
                            Label(L("选择本地图片…"), systemImage: "photo")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        if meta.editedFields.contains("coverUrl"),
                           let baselineCover = baselineMeta?.work.coverUrl,
                           baselineCover != meta.work.coverUrl {
                            Button(L("恢复原封面")) {
                                editMetaField("coverUrl", keyPath: \.coverUrl, value: baselineCover)
                                coverError = nil
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }

                    if let coverError {
                        Text(coverError).font(.caption2).foregroundStyle(.orange)
                    } else if LocalCoverStore.isLocalCover(meta.work.coverUrl) {
                        Text(L("当前使用本地自定义封面，刷新资料时不会覆盖。"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(L("建议 4:3 横图（PNG / JPG / WebP / HEIC）"))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer(minLength: 0)
            }

            Divider()

            HStack(alignment: .top, spacing: 12) {
                SettingsFieldBlock(label: L("标题")) {
                    TextField("", text: Binding(
                        get: { meta.work.title ?? "" },
                        set: { editMetaField("title", keyPath: \.title, value: $0) }
                    ))
                    .formFieldStyle()
                }

                SettingsFieldBlock(label: L("社团")) {
                    TextField("", text: Binding(
                        get: { meta.work.circle ?? "" },
                        set: { editMetaField("circle", keyPath: \.circle, value: $0) }
                    ))
                    .formFieldStyle()
                }
                .frame(maxWidth: 240)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L("简介"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                TextEditor(text: Binding(
                    get: { meta.work.description ?? "" },
                    set: { editMetaField("description", keyPath: \.description, value: $0) }
                ))
                .font(.system(size: 12.5))
                .scrollContentBackground(.hidden)
                .frame(height: 108)
                .padding(8)
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
            }

            // 更多作品信息（折叠收纳）
            DisclosureGroup(
                isExpanded: $showMoreFields,
                content: {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            metaTextField(L("发售日期"), field: "releaseDate", keyPath: \.releaseDate)
                            metaTextField(L("系列"), field: "series", keyPath: \.series)
                        }
                        metaListField(L("题材标签"), field: "tags", keyPath: \.tags)
                        HStack(spacing: 12) {
                            metaListField(L("语言代码"), field: "languages", keyPath: \.languages)
                            metaTextField(L("原版系统"), field: "supportedSystems", keyPath: \.supportedSystems)
                        }
                        HStack(spacing: 12) {
                            metaListField(L("制作"), field: "creators", keyPath: \.creators)
                            metaListField(L("配音"), field: "voiceActors", keyPath: \.voiceActors)
                        }
                        Text(L("多项用顿号或逗号分隔；语言代码如 JPN、ENG、CHI_HANS。"))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.top, 10)
                },
                label: {
                    Text(L("更多作品信息（发售日期、标签、制作与配音）"))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            )
            .padding(12)
            .background(Color.tsumigeyaSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

            // 关联编号与手改摘要（只读）
            HStack(spacing: 10) {
                Text(meta.work.isExternal ? meta.work.sourceLabel : meta.work.rj)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.tsumigeyaSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
                    .textSelection(.enabled)

                if !meta.editedFields.isEmpty {
                    Text(String(format: L("已手改：%@"), "\(meta.editedFields.map(metadataFieldName).joined(separator: "、"))"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Text(L("如需更换关联作品，请在详情页点击「更换关联」"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func metadataFieldName(_ field: String) -> String {
        ["title": L("标题"), "titleSub": L("副标题"), "circle": L("社团"), "description": L("简介"),
         "coverUrl": L("封面"), "workType": L("作品类型"), "ageRating": L("年龄分级"), "releaseDate": L("发售日期"),
         "series": L("系列"), "tags": L("标签"), "languages": L("语言"), "creators": L("制作"), "voiceActors": L("配音"),
         "supportedSystems": L("原版系统")][field] ?? L("其他字段")
    }

    private func metaTextField(_ title: String, field: String, keyPath: WritableKeyPath<DlsiteWork, String?>) -> some View {
        SettingsFieldBlock(label: title) {
            TextField("", text: Binding(
                get: { metaDraft?.work[keyPath: keyPath] ?? "" },
                set: { editMetaField(field, keyPath: keyPath, value: $0) }
            ))
            .formFieldStyle()
        }
    }

    private func metaListField(_ title: String, field: String, keyPath: WritableKeyPath<DlsiteWork, [String]>) -> some View {
        SettingsFieldBlock(label: title) {
            TextField("", text: Binding(
                get: { metaListText[field] ?? metaDraft?.work[keyPath: keyPath].joined(separator: "、") ?? "" },
                set: { value in
                    metaListText[field] = value
                    guard var meta = metaDraft, let baseline = baselineMeta else { return }
                    let values = value.components(separatedBy: CharacterSet(charactersIn: "、,，"))
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    meta.work[keyPath: keyPath] = values
                    if values == baseline.work[keyPath: keyPath] && !baseline.editedFields.contains(field) {
                        meta.editedFields.removeAll { $0 == field }
                    } else if !meta.editedFields.contains(field) {
                        meta.editedFields.append(field)
                    }
                    metaDraft = meta
                }
            ))
            .formFieldStyle()
        }
    }

    private func editMetaField(
        _ field: String, keyPath: WritableKeyPath<DlsiteWork, String?>, value: String
    ) {
        guard var meta = metaDraft, let originalMeta = baselineMeta else { return }
        let originalValue = originalMeta.work[keyPath: keyPath]
        if value == (originalValue ?? "") {
            meta.work[keyPath: keyPath] = originalValue
            if !originalMeta.editedFields.contains(field) {
                meta.editedFields.removeAll { $0 == field }
            }
        } else {
            meta.work[keyPath: keyPath] = value
            if !meta.editedFields.contains(field) {
                meta.editedFields.append(field)
            }
        }
        metaDraft = meta
    }

    private func pickLocalCover() {
        coverError = nil
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        panel.message = L("选择一张本地图片作为作品封面（PNG / JPG / WebP / GIF / HEIC）")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let localAddress = try LocalCoverStore.save(sourceFileURL: url, dataDir: dataDir, gameId: gameId)
            editMetaField("coverUrl", keyPath: \.coverUrl, value: localAddress)
        } catch {
            coverError = error.localizedDescription
        }
    }
}
