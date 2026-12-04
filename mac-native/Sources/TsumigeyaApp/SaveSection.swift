// 存档管理子页：面向普通玩家的存档概览、一键备份/恢复与拖拽还原体验；
// 列表、结果和业务操作由 AppStore 创建的 SaveSession 管理。
// 位置未知、有效空目录和已有存档严格三态分开显示，按钮禁用不替代会话层的安全检查。
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import TsumigeyaCore

struct SaveSection: View {
    let game: GameRecord
    @Environment(AppStore.self) private var store: AppStore

    var body: some View {
        let session = store.saveSession(for: game)
        SaveSessionContent(session: session).id(session.id)
    }
}

private struct SaveSessionContent: View {
    @Environment(AppStore.self) private var store: AppStore
    var session: SaveSession

    @State private var isDropTargeted = false
    @State private var showConfigFiles = false
    @State private var showLocationDetails = false

    private var game: GameRecord { session.game }
    private var listing: SaveListing? { session.listing }
    private var isWorking: Bool { session.isWorking }
    private var message: (text: String, isError: Bool)? { session.message }
    private var overridePath: String? { session.overridePath }
    private var isRunning: Bool { store.runningGames[game.id] != nil }
    private var canExport: Bool { session.canExport }

    private var slots: [SaveItem] {
        (listing?.items ?? []).filter { !$0.isConfig }
    }

    private var configs: [SaveItem] {
        (listing?.items ?? []).filter { $0.isConfig }
    }

    private var totalBytes: Int64 {
        (listing?.items ?? []).compactMap(\.size).reduce(0, +)
    }

    private var latestModified: Date? {
        slots.compactMap(\.modified).max() ?? (listing?.items ?? []).compactMap(\.modified).max()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let listing {
                overviewHeroCard(listing: listing)

                if let message {
                    messageBanner(message)
                }

                if listing.dir != nil {
                    if !slots.isEmpty {
                        saveSlotsCard
                    }
                    if !configs.isEmpty {
                        configFilesCard
                    }
                    if !isRunning {
                        dragDropRestoreZone
                    }
                }

                if listing.dir != nil || overridePath != nil {
                    locationAdvancedCard(listing: listing)
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(L("正在读取存档信息…"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !isRunning, listing?.dir != nil,
                  let zip = urls.first(where: { $0.isFileURL && $0.pathExtension.lowercased() == "zip" }) else {
                return false
            }
            session.importArchive(at: zip)
            return true
        } isTargeted: { targeted in
            guard !isRunning, listing?.dir != nil else { isDropTargeted = false; return }
            withAnimation(.easeInOut(duration: 0.14)) { isDropTargeted = targeted }
        }
        .onAppear { session.reload() }
        .onChange(of: store.runningGames[game.id]) { _, _ in session.reload() }
    }

    // MARK: - 顶部存档概览与快捷操作 Hero 卡片

    private func overviewHeroCard(listing: SaveListing) -> some View {
        let isKnown = listing.dir != nil
        let hasSlots = !slots.isEmpty

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(heroBadgeBackground(isKnown: isKnown, hasSlots: hasSlots))
                        .frame(width: 40, height: 40)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(heroBadgeBorder(isKnown: isKnown, hasSlots: hasSlots))
                        )
                    Image(systemName: heroBadgeIcon(isKnown: isKnown, hasSlots: hasSlots))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(heroBadgeForeground(isKnown: isKnown, hasSlots: hasSlots))
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(heroTitle(isKnown: isKnown, hasSlots: hasSlots))
                        .font(.system(size: 15, weight: .semibold))
                    Text(heroSubtitle(isKnown: isKnown, hasSlots: hasSlots))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                locationStatusPill(isKnown: isKnown, hasSlots: hasSlots)
            }

            if isRunning {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(L("游戏正在运行，请先退出游戏后再备份、恢复或更改存档位置。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
            }

            heroActionsRow(listing: listing)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private func heroBadgeIcon(isKnown: Bool, hasSlots: Bool) -> String {
        if !isKnown { return "questionmark.folder.fill" }
        return hasSlots ? "archivebox.fill" : "tray"
    }

    private func heroBadgeForeground(isKnown: Bool, hasSlots: Bool) -> Color {
        if !isKnown { return .orange }
        return hasSlots ? .green : .secondary
    }

    private func heroBadgeBackground(isKnown: Bool, hasSlots: Bool) -> Color {
        if !isKnown { return Color.orange.opacity(0.14) }
        return hasSlots ? Color.green.opacity(0.14) : Color.tsumigeyaSurface
    }

    private func heroBadgeBorder(isKnown: Bool, hasSlots: Bool) -> Color {
        if !isKnown { return Color.orange.opacity(0.35) }
        return hasSlots ? Color.green.opacity(0.35) : Color.tsumigeyaBorder
    }

    private func heroTitle(isKnown: Bool, hasSlots: Bool) -> String {
        if !isKnown {
            return overridePath == nil ? L("未找到存档位置") : L("指定的存档文件夹不可用")
        }
        if hasSlots {
            return String(format: L("共 %lld 个游戏存档"), Int64(slots.count))
        }
        return L("暂无游戏存档")
    }

    private func heroSubtitle(isKnown: Bool, hasSlots: Bool) -> String {
        if !isKnown {
            return overridePath == nil
                ? L("暂未能自动识别此游戏的存档位置，你可以手动指定存档所在的文件夹。")
                : L("之前指定的文件夹可能已被移动或删除，请重新选择或恢复自动识别。")
        }
        if hasSlots {
            var parts: [String] = []
            if let latest = latestModified {
                parts.append(String(format: L("最近保存于 %@"), shortDate(latest)))
            }
            if totalBytes > 0 {
                parts.append(String(format: L("共 %@"), formatBytes(totalBytes)))
            }
            return parts.isEmpty
                ? L("你可以随时将全部存档打包备份，或在换设备后一键恢复。")
                : parts.joined(separator: " · ")
        }
        return L("进入游戏并保存一次进度后，存档会自动出现在这里。")
    }

    @ViewBuilder
    private func locationStatusPill(isKnown: Bool, hasSlots: Bool) -> some View {
        if !isKnown {
            statusPill(text: L("未定位"), dot: .orange, tint: .orange, bg: Color.orange.opacity(0.12))
        } else if overridePath != nil {
            statusPill(text: L("手动指定"), dot: nil, tint: .secondary, bg: Color.tsumigeyaSurface, bordered: true)
        } else if hasSlots {
            statusPill(text: L("自动识别"), dot: .green, tint: .green, bg: Color.green.opacity(0.12))
        } else {
            statusPill(text: L("自动识别"), dot: nil, tint: .secondary, bg: Color.tsumigeyaSurface, bordered: true)
        }
    }

    private func statusPill(
        text: String, dot: Color?, tint: Color, bg: Color, bordered: Bool = false
    ) -> some View {
        HStack(spacing: 5) {
            if let dot {
                Circle().fill(dot).frame(width: 6, height: 6)
            }
            Text(text)
                .font(.caption.weight(.medium))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(bg, in: Capsule())
        .overlay(Capsule().strokeBorder(bordered ? Color.tsumigeyaBorder : Color.clear))
    }

    @ViewBuilder
    private func heroActionsRow(listing: SaveListing) -> some View {
        if isWorking {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("正在处理存档…"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } else if let directory = listing.dir {
            HStack(spacing: 10) {
                let exportEnabled = !isRunning && canExport
                Button {
                    doExport()
                } label: {
                    Label(L("备份存档"), systemImage: "square.and.arrow.up")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(exportEnabled ? Color.tsumigeyaPrimaryLabel : Color.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            exportEnabled ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(exportEnabled ? Color.clear : Color.tsumigeyaBorder)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!exportEnabled)
                .help(isRunning
                      ? L("游戏正在运行，请先退出游戏后再备份")
                      : (canExport ? L("将全部存档打包保存为一个 .zip 备份文件") : L("还没有可备份的游戏存档")))

                Button {
                    doImport()
                } label: {
                    Label(L("恢复存档…"), systemImage: "square.and.arrow.down")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .disabled(isRunning)
                .help(isRunning
                      ? L("游戏正在运行，请先退出游戏后再恢复")
                      : L("从 .zip 备份恢复存档（恢复前会自动备份现有存档）"))

                Button {
                    revealDirectory(directory)
                } label: {
                    Label(L("打开文件夹"), systemImage: "folder")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .help(L("在访达中打开存档所在文件夹"))
            }
        } else {
            HStack(spacing: 10) {
                Button {
                    chooseSaveDirectory()
                } label: {
                    Label(
                        overridePath == nil ? L("手动指定存档文件夹…") : L("重新选择文件夹…"),
                        systemImage: "folder.badge.plus"
                    )
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.tsumigeyaPrimaryLabel)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.tsumigeyaPrimaryFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isRunning)

                if overridePath != nil {
                    Button(L("恢复自动识别")) {
                        clearSaveDirectoryOverride()
                    }
                    .buttonStyle(.bordered)
                    .disabled(isRunning)
                }
            }
        }
    }

    // MARK: - 操作结果提示条

    private func messageBanner(_ message: (text: String, isError: Bool)) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: message.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(message.isError ? .orange : .green)
            Text(message.text)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(3)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            if let archivePath = session.lastExportedArchivePath, !message.isError {
                Button(L("在访达中显示")) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: archivePath)])
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            (message.isError ? Color.orange : Color.green).opacity(0.09),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder((message.isError ? Color.orange : Color.green).opacity(0.25))
        )
    }

    // MARK: - 玩家可读的存档列表卡片

    private var saveSlotsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("存档列表"))
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(L("备份时会自动打包全部存档与设置"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            VStack(spacing: 0) {
                ForEach(Array(slots.enumerated()), id: \.element.id) { idx, item in
                    if idx > 0 {
                        Divider().padding(.leading, 48)
                    }
                    saveSlotRow(item)
                }
            }
            .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private func saveSlotRow(_ item: SaveItem) -> some View {
        let friendlyTitle = item.displayTitle
        let showRawFileName = friendlyTitle != item.name

        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.tsumigeyaCard)
                    .frame(width: 28, height: 28)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.tsumigeyaBorder)
                    )
                if let slot = item.slotNumber {
                    Text("\(slot)")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                } else {
                    Image(systemName: item.name.lowercased().contains("file0") || item.name.lowercased().contains("auto")
                          ? "clock.arrow.circlepath"
                          : "doc.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(friendlyTitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if showRawFileName {
                    Text(item.name)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                if let modified = item.modified {
                    Text(shortDate(modified))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let size = item.size {
                    Text(formatBytes(size))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    // MARK: - 游戏设置与全局文件（折叠收纳）

    private var configFilesCard: some View {
        DisclosureGroup(
            isExpanded: $showConfigFiles,
            content: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("保存了音量、画廊解锁或系统偏好等全局数据，备份存档时会自动一并打包。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    VStack(spacing: 0) {
                        ForEach(Array(configs.enumerated()), id: \.element.id) { idx, item in
                            if idx > 0 { Divider().padding(.leading, 12) }
                            HStack(spacing: 10) {
                                Image(systemName: "gearshape")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.displayTitle)
                                        .font(.system(size: 12.5, weight: .medium))
                                    if item.displayTitle != item.name {
                                        Text(item.name)
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                Spacer()
                                if let size = item.size {
                                    Text(formatBytes(size))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                if let modified = item.modified {
                                    Text(shortDate(modified))
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        }
                    }
                    .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
                }
                .padding(.top, 10)
            },
            label: {
                HStack(spacing: 6) {
                    Text(L("游戏设置与全局文件"))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text(String(format: L("共 %lld 项"), Int64(configs.count)))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        )
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    // MARK: - 拖拽恢复提示区

    private var dragDropRestoreZone: some View {
        HStack(spacing: 12) {
            Image(systemName: isDropTargeted ? "arrow.down.circle.fill" : "arrow.down.doc")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isDropTargeted ? Color.tsumigeyaLink : .secondary)
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(isDropTargeted
                     ? L("松开鼠标即可恢复这个存档包")
                     : L("也可以直接把存档备份（.zip）拖到这里恢复"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(isDropTargeted ? .primary : .secondary)
                Text(L("恢复前会自动备份现有存档，不用担心误覆盖丢失进度。"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isDropTargeted ? Color.tsumigeyaLink.opacity(0.08) : Color.tsumigeyaSurface.opacity(0.55),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Color.tsumigeyaLink : Color.tsumigeyaBorder,
                    style: StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 1, dash: [5, 4])
                )
        )
    }

    // MARK: - 存档位置与高级选项（折叠收纳）

    private func locationAdvancedCard(listing: SaveListing) -> some View {
        DisclosureGroup(
            isExpanded: $showLocationDetails,
            content: {
                VStack(alignment: .leading, spacing: 10) {
                    if let directory = listing.dir {
                        Text(displayPath(directory))
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(directory)
                    } else if let overridePath {
                        Text(displayPath(overridePath))
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(overridePath)
                    }

                    HStack(spacing: 8) {
                        if let directory = listing.dir {
                            Button {
                                copyDirectoryPath(directory)
                            } label: {
                                Label(L("复制路径"), systemImage: "doc.on.doc")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        Button(overridePath == nil ? L("手动指定其他文件夹…") : L("更改文件夹…")) {
                            chooseSaveDirectory()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isRunning || isWorking)
                        .help(isRunning ? L("游戏正在运行，不能更改存档目录") : L("只记录目录位置，不会移动存档文件"))

                        if overridePath != nil {
                            Button(L("恢复自动识别")) {
                                clearSaveDirectoryOverride()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(isRunning || isWorking)
                        }
                    }

                    Text(L("更改存档位置只影响启动器的读取与备份目标，不会移动你原有的存档文件。"))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .padding(.top, 10)
            },
            label: {
                HStack(spacing: 8) {
                    Text(L("存档位置与高级选项"))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                    if let directory = listing.dir {
                        Text((directory as NSString).lastPathComponent)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
        )
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    // MARK: - 交互操作

    private func displayPath(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }

    private func revealDirectory(_ path: String) {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }

    private func copyDirectoryPath(_ path: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
        session.reportCopiedPath()
    }

    private func chooseSaveDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = L("选择目录")
        panel.message = L("选择存档目录（不会移动现有文件）")
        if let overridePath {
            panel.directoryURL = URL(fileURLWithPath: overridePath)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        session.setDirectory(url.path)
    }

    private func clearSaveDirectoryOverride() {
        session.setDirectory(nil)
    }

    private func doExport() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("导出到这里")
        panel.message = L("选择存放导出存档包的目录")
        let downloads = URL(fileURLWithPath: (NSHomeDirectory() as NSString).appendingPathComponent("Downloads"))
        panel.directoryURL = downloads
        guard panel.runModal() == .OK, let url = panel.url else { return }
        session.exportArchive(outputDirectory: url.path)
    }

    private func doImport() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.zip]
        panel.message = L("选择要导入的存档包（现有存档会先备份）")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        session.importArchive(at: url)
    }

    private func formatBytes(_ bytes: Int64) -> String { ByteFormat.human(bytes) }

    private func shortDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = InterfaceLanguageStore.shared.resolved.locale
        f.dateFormat = "MM-dd HH:mm"
        return f.string(from: date)
    }
}
