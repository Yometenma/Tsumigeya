// 作品信息草稿编辑区块：把 DLsite 元数据的字段绑到内存草稿上。
//
// 拆分自 `GameEditView.swift`（纯搬运，行为不变）：手改标记（D26）必须跟着字段
// 一起走，与保存逻辑分开后这一块才能单独核对。
import SwiftUI
import TsumigeyaCore

/// 编辑页「作品信息」区块（含标题行）。
struct GameEditMetadataSection: View {
    @Binding var metaDraft: GameDlsiteMeta?
    @Binding var metaListText: [String: String]
    /// 保存基线：输入回到原值时靠它判断「手改标记该不该撤销」。
    let baselineMeta: GameDlsiteMeta?
    @Binding var isOpen: Bool

    /// ⚠️ **只在有元数据时显示区块内容**（没抓过就没有可改的东西）。
    ///    但仍显示标题行 —— 让用户知道「这里能改元数据」，
    ///    并给一个「去详情页抓取」的提示。
    var body: some View {
        Section {
            if isOpen {
                if let meta = metaDraft {
                    metaEditFields(meta)
                } else {
                    Label(L("还没有作品信息。可先到详情页查找 DLsite，或选择其他游戏进行 AI 补全／手动填写。"),
                          systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            editSectionHeader(L("作品信息"), L("标题 / 社团 / 简介（手改的值不会被刷新覆盖）"),
                      isOpen: $isOpen)
        }
    }

    // MARK: - 字段

    /// 元数据编辑字段。
    ///
    /// ⚠️⚠️ **用户改过的字段必须记进 `editedFields`**（D26）：
    ///    否则下次「刷新」时会被 DLsite 的值覆盖 —— 用户手改的值属于用户。
    ///
    /// ⚠️ **`rj` 不在可编辑列表里**（D25）：改 RJ 等于换一部作品，
    ///    那应该重新搜索/重新添加，而不是在编辑页手打。
    @ViewBuilder
    private func metaEditFields(_ meta: GameDlsiteMeta) -> some View {
        // 标题
        HStack(spacing: 10) {
            Text(L("标题"))
                .font(.callout).foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            TextField("", text: Binding(
                get: { meta.work.title ?? "" },
                set: { editMetaField("title", keyPath: \.title, value: $0) }
            ))
            .textFieldStyle(.roundedBorder)
        }

        // 社团
        HStack(spacing: 10) {
            Text(L("社团"))
                .font(.callout).foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            TextField("", text: Binding(
                get: { meta.work.circle ?? "" },
                set: { editMetaField("circle", keyPath: \.circle, value: $0) }
            ))
            .textFieldStyle(.roundedBorder)
        }

        // 简介（多行）
        VStack(alignment: .leading, spacing: 4) {
            Text(L("简介"))
                .font(.callout).foregroundStyle(.secondary)
            TextEditor(text: Binding(
                get: { meta.work.description ?? "" },
                set: { editMetaField("description", keyPath: \.description, value: $0) }
            ))
            .font(.system(size: 12))
            .frame(height: 90)
            .padding(4)
            .background(Color(nsColor: .textBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5)
                .strokeBorder(Color.secondary.opacity(0.25)))
        }

        DisclosureGroup(L("更多作品信息")) {
            metaTextField(L("发售日期"), field: "releaseDate", keyPath: \.releaseDate)
            metaTextField(L("系列"), field: "series", keyPath: \.series)
            metaListField(L("题材标签"), field: "tags", keyPath: \.tags)
            metaListField(L("语言代码"), field: "languages", keyPath: \.languages)
            metaListField(L("制作"), field: "creators", keyPath: \.creators)
            metaListField(L("配音"), field: "voiceActors", keyPath: \.voiceActors)
            metaTextField(L("原版系统"), field: "supportedSystems", keyPath: \.supportedSystems)
            Text(L("多项内容用顿号或逗号分隔；语言代码如 JPN、ENG、CHI_HANS。手动修改后刷新会保留。"))
                .font(.caption).foregroundStyle(.secondary)
        }

        // RJ（只读 —— 不可编辑，D25）
        HStack(spacing: 10) {
            Text("RJ")
                .font(.callout).foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            Text(meta.work.isExternal ? meta.work.sourceLabel : meta.work.rj)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
            Spacer()
            if !meta.editedFields.isEmpty {
                Text(String(format: L("已手改：%@"), "\(meta.editedFields.map(metadataFieldName).joined(separator: "、"))"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        Text(L("需要更换作品时，请在详情页选择「更换关联」，无需重新添加游戏。"))
            .font(.caption2)
            .foregroundStyle(.secondary)
    }

    private func metadataFieldName(_ field: String) -> String {
        ["title": L("标题"), "titleSub": L("副标题"), "circle": L("社团"), "description": L("简介"),
         "coverUrl": L("封面"), "workType": L("作品类型"), "ageRating": L("年龄分级"), "releaseDate": L("发售日期"),
         "series": L("系列"), "tags": L("标签"), "languages": L("语言"), "creators": L("制作"), "voiceActors": L("配音"),
         "supportedSystems": L("原版系统")][field] ?? L("其他字段")
    }

    private func metaTextField(_ title: String, field: String, keyPath: WritableKeyPath<DlsiteWork, String?>) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
            TextField("", text: Binding(
                get: { metaDraft?.work[keyPath: keyPath] ?? "" },
                set: { editMetaField(field, keyPath: keyPath, value: $0) }
            )).textFieldStyle(.roundedBorder)
        }
    }

    private func metaListField(_ title: String, field: String, keyPath: WritableKeyPath<DlsiteWork, [String]>) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary).frame(width: 70, alignment: .leading)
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
                    } else if !meta.editedFields.contains(field) { meta.editedFields.append(field) }
                    metaDraft = meta
                }
            )).textFieldStyle(.roundedBorder)
        }
    }

    private func editMetaField(
        _ field: String, keyPath: WritableKeyPath<DlsiteWork, String?>, value: String
    ) {
        guard var meta = metaDraft, let originalMeta = baselineMeta else { return }
        let originalValue = originalMeta.work[keyPath: keyPath]
        // 撤销输入到原值时，同时撤销本次新增的手改标记；保留原有标记。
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
}
