// Wine 游戏内置内存修改器（类 Cheat Engine）：支持数值扫描、实时修改、数值锁定、静态地址表与十六进制内存查看。
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TsumigeyaCore

struct WineMemoryTrainerView: View {
    @Bindable var session: WineMemorySession
    @Environment(AppStore.self) private var store: AppStore

    private enum WorkspaceTab: String, CaseIterable, Identifiable {
        case scanner
        case table
        case hex

        var id: String { rawValue }
    }

    @State private var activeTab: WorkspaceTab = .scanner
    @State private var editingResultAddress: String?
    @State private var resultDraft = ""
    @State private var batchWriteValue = ""

    @State private var editingEntryValueID: String?
    @State private var entryValueDraft = ""
    @State private var editingEntryLabelID: String?
    @State private var entryLabelDraft = ""

    @State private var showManualAddSheet = false
    @State private var manualLabel = ""
    @State private var manualAddress = ""
    @State private var manualType: WineMemoryValueType = .i32

    @State private var selectedDumpOffset: Int?

    private var isGameRunning: Bool { store.runningGames[session.game.id] != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let error = session.errorMessage {
                bannerView(text: error, isError: true) {
                    session.errorMessage = nil
                }
            } else if let notice = session.statusNotice {
                bannerView(text: notice, isError: false) {
                    session.statusNotice = nil
                }
            }

            connectionCard

            if session.isConnected {
                tabSelector

                switch activeTab {
                case .scanner:
                    scannerTab
                case .table:
                    addressTableTab
                case .hex:
                    hexInspectorTab
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(L("绿色「模块+偏移」地址在重启游戏后会自动重算复用；修改数值前建议先备份存档。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
        }
        .sheet(isPresented: $showManualAddSheet) {
            manualAddSheet
        }
    }

    // MARK: - 提示条

    private func bannerView(text: String, isError: Bool, onDismiss: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .red : .green)
            Text(text)
                .font(.callout)
                .textSelection(.enabled)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            (isError ? Color.red : Color.green).opacity(0.09),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder((isError ? Color.red : Color.green).opacity(0.25))
        )
    }

    // MARK: - 连接与进程栏

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(session.isAttached ? Color.green.opacity(0.14) : Color.tsumigeyaSurface)
                        .frame(width: 38, height: 38)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(session.isAttached ? Color.green.opacity(0.35) : Color.tsumigeyaBorder)
                        )
                    Image(systemName: session.isAttached ? "memorychip.fill" : "memorychip")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(session.isAttached ? .green : .secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Windows 内存修改器"))
                        .font(.system(size: 14.5, weight: .semibold))
                    Text(connectionSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                if session.connectionState == .connecting {
                    ProgressView()
                        .controlSize(.small)
                } else if session.isConnected {
                    Button(L("断开")) {
                        session.disconnect()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if session.connectionState == .disconnected {
                HStack(spacing: 10) {
                    if !isGameRunning {
                        Button {
                            store.launch(game: session.game)
                        } label: {
                            Label(L("先启动游戏"), systemImage: "play.fill")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(Color.tsumigeyaPrimaryLabel)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(Color.tsumigeyaPrimaryFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        session.connect()
                    } label: {
                        Label(L("连接游戏进程"), systemImage: "bolt.horizontal.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(isGameRunning ? Color.tsumigeyaPrimaryLabel : .primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                isGameRunning ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(isGameRunning ? Color.clear : Color.tsumigeyaBorder)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!store.isWineBackendReady(for: session.game))
                }
            } else if session.isConnected {
                Divider()
                HStack(spacing: 8) {
                    Text(L("目标进程"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    Picker("", selection: Binding(
                        get: { session.attachedProcess?.pid ?? 0 },
                        set: { newPID in
                            if newPID != 0 {
                                Task { await session.attach(pid: newPID) }
                            }
                        }
                    )) {
                        if session.attachedProcess == nil {
                            Text(L("请选择进程…")).tag(UInt32(0))
                        }
                        ForEach(session.visibleProcesses) { proc in
                            Text("\(proc.name) (PID \(proc.pid)\(proc.is32Bit ? " · 32位" : " · 64位"))")
                                .tag(proc.pid)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)

                    Button {
                        Task { await session.refreshProcesses(autoAttach: session.attachedProcess == nil) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(L("刷新容器内进程列表"))

                    Toggle(L("系统进程"), isOn: $session.showSystemProcesses)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private var connectionSubtitle: String {
        switch session.connectionState {
        case .disconnected:
            if isGameRunning {
                return L("游戏正在运行。点击「连接游戏进程」即可实时搜索、修改与锁定游戏内存数值。")
            }
            return L("在同一个 Wine 容器内读写游戏内存，支持常见整数、浮点、文本与字节数组扫描。")
        case .connecting:
            return L("正在同 Wine 容器内启动轻量内存助手并枚举进程…")
        case .connected:
            if let proc = session.attachedProcess {
                return String(
                    format: L("已附加 %@（PID %lld · %@ · %lld 个模块）"),
                    proc.name,
                    Int64(proc.pid),
                    proc.is32Bit ? "32-bit" : "64-bit",
                    proc.modules.count
                )
            }
            return L("助手已就绪，但当前容器内未检测到游戏进程。请启动游戏后点击刷新。")
        }
    }

    // MARK: - 工作区切换

    private var tabSelector: some View {
        HStack(spacing: 6) {
            tabPill(.scanner, title: L("数值扫描"), icon: "magnifyingglass")
            tabPill(
                .table,
                title: session.entries.isEmpty
                    ? L("地址表")
                    : String(format: L("地址表 (%lld)"), session.entries.count),
                icon: "list.bullet.rectangle"
            )
            tabPill(.hex, title: L("内存查看"), icon: "doc.text.magnifyingglass")
            Spacer()
            if session.frozenCount > 0 {
                HStack(spacing: 4) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10))
                    Text(String(format: L("已锁定 %lld"), session.frozenCount))
                        .font(.caption.weight(.medium))
                }
                .foregroundStyle(.blue)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.blue.opacity(0.12), in: Capsule())
            }
        }
    }

    private func tabPill(_ tab: WorkspaceTab, title: String, icon: String) -> some View {
        let selected = activeTab == tab
        return Button {
            activeTab = tab
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                Text(title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? Color.tsumigeyaPrimaryLabel : .secondary)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                selected ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? Color.clear : Color.tsumigeyaBorder)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tab 1: 数值扫描

    private var scannerTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            scanControlCard
            scanResultsCard
        }
    }

    private var scanControlCard: some View {
        let isFirst = session.scanStep == 0
        let compareOptions = isFirst
            ? WineMemoryCompareMode.firstScanOptions(for: session.valueType)
            : WineMemoryCompareMode.nextScanOptions

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("数据类型"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("", selection: $session.valueType) {
                        ForEach(WineMemoryValueType.orderedForUI) { type in
                            Text(type.displayName).tag(type)
                        }
                    }
                    .labelsHidden()
                    .disabled(!isFirst || session.isScanning)
                    .onChange(of: session.valueType) { _, _ in
                        session.onValueTypeChanged()
                    }
                }
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 4) {
                    Text(L("比较条件"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("", selection: $session.compareMode) {
                        ForEach(compareOptions) { mode in
                            Text(compareModeTitle(mode)).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .disabled(session.isScanning)
                }
                .frame(maxWidth: .infinity)
            }

            if session.compareMode.needsSingleValue || session.compareMode.needsRange {
                HStack(spacing: 8) {
                    TextField(valuePlaceholder, text: $session.scanValue)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .onSubmit {
                            Task {
                                if isFirst { await session.performFirstScan() }
                                else { await session.performNextScan() }
                            }
                        }

                    if session.compareMode.needsRange {
                        Text("–").foregroundStyle(.secondary)
                        TextField(L("上限数值"), text: $session.scanValue2)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                            .onSubmit {
                                Task {
                                    if isFirst { await session.performFirstScan() }
                                    else { await session.performNextScan() }
                                }
                            }
                    }
                }
            }

            HStack(spacing: 14) {
                if session.valueType.supportsHexInput {
                    Toggle(L("十六进制"), isOn: $session.hexInput)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }
                if isFirst && session.valueType.isNumeric {
                    Toggle(L("快速对齐"), isOn: $session.alignedScan)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                        .help(L("按数据类型字节对齐扫描，速度更快"))
                }
                if isFirst {
                    Toggle(L("仅可写内存"), isOn: $session.writableOnly)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                        .help(L("跳过只读代码段，大幅提升速度并减少误报"))
                }
                Spacer()
            }

            HStack(spacing: 8) {
                if isFirst {
                    Button {
                        Task { await session.performFirstScan() }
                    } label: {
                        Label(
                            session.isScanning ? L("扫描中…") : L("首次扫描"),
                            systemImage: "magnifyingglass"
                        )
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.tsumigeyaPrimaryLabel)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.tsumigeyaPrimaryFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!session.isAttached || session.isScanning)
                } else {
                    Button {
                        Task { await session.performNextScan() }
                    } label: {
                        Label(
                            session.isScanning ? L("筛选中…") : L("再次扫描"),
                            systemImage: "line.3.horizontal.decrease.circle.fill"
                        )
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.tsumigeyaPrimaryLabel)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.tsumigeyaPrimaryFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!session.isAttached || session.isScanning || !session.valueType.isNumeric)

                    Button(L("撤销上步")) {
                        Task { await session.undoScan() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!session.canUndo || session.isScanning)

                    Button(L("重新扫描")) {
                        Task { await session.resetScan() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(session.isScanning)
                }

                if session.isScanning {
                    ProgressView()
                        .controlSize(.small)
                }

                Spacer()

                if session.scanStep > 0 {
                    HStack(spacing: 6) {
                        Text(String(format: L("命中 %lld"), session.totalCount))
                            .font(.caption.weight(.semibold).monospacedDigit())
                        if let ms = session.lastDurationMs {
                            Text("· \(ms)ms")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.tsumigeyaSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private var scanResultsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("扫描结果"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if session.scanResults.count > 0 && session.scanResults.count <= 50 {
                    HStack(spacing: 6) {
                        TextField(L("批量改值"), text: $batchWriteValue)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                            .frame(width: 96)
                        Button(L("全部写入")) {
                            let val = batchWriteValue
                            guard !val.isEmpty else { return }
                            Task { await session.writeAllScanResults(newValue: val) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(batchWriteValue.isEmpty)
                    }
                }
            }

            if session.scanStep == 0 {
                Text(L("输入当前游戏中的数值（例如金币、HP）并点击「首次扫描」；游戏中让数值发生变化后，再使用「再次扫描」逐步缩小范围。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .center)
            } else if session.isUnknownSnapshot {
                Text(L("已记录初始内存快照。请回到游戏中让目标数值发生变化，然后选择「增加了 / 减少了 / 数值变化」并点击「再次扫描」。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .center)
            } else if session.scanResults.isEmpty {
                Text(L("没有匹配的候选地址。可点击「撤销上步」或「重新扫描」。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                if session.totalCount > session.scanResults.count {
                    Text(String(format: L("共命中 %lld 条，仅显示前 %lld 条，请继续「再次扫描」缩小范围。"), session.totalCount, session.scanResults.count))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text(L("地址")).frame(width: 155, alignment: .leading)
                        Text(L("当前值")).frame(maxWidth: .infinity, alignment: .leading)
                        Text(L("上次值")).frame(width: 80, alignment: .trailing)
                        Text(L("操作")).frame(width: 96, alignment: .trailing)
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.tsumigeyaSurface.opacity(0.6))

                    Divider()

                    LazyVStack(spacing: 0) {
                        ForEach(session.scanResults) { item in
                            scanResultRow(item)
                            Divider()
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private func scanResultRow(_ item: WineMemoryScanItem) -> some View {
        let changed = item.value != item.previousValue
        let isStatic = item.moduleOffset != nil && !(item.moduleOffset ?? "").isEmpty

        return HStack(spacing: 8) {
            Text(item.displayAddress)
                .font(.system(size: 11.5, weight: isStatic ? .semibold : .regular, design: .monospaced))
                .foregroundStyle(isStatic ? .green : .primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 155, alignment: .leading)
                .textSelection(.enabled)

            if editingResultAddress == item.address {
                HStack(spacing: 4) {
                    TextField("", text: $resultDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                        .onSubmit {
                            let val = resultDraft
                            editingResultAddress = nil
                            Task { await session.writeScanItem(item, newValue: val) }
                        }
                    Button {
                        let val = resultDraft
                        editingResultAddress = nil
                        Task { await session.writeScanItem(item, newValue: val) }
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.caption2.weight(.bold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(item.value)
                    .font(.system(size: 12, weight: changed ? .semibold : .regular, design: .monospaced))
                    .foregroundStyle(changed ? .orange : .primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        editingResultAddress = item.address
                        resultDraft = item.value
                    }
            }

            Text(item.previousValue)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 80, alignment: .trailing)

            HStack(spacing: 4) {
                Button {
                    editingResultAddress = item.address
                    resultDraft = item.value
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help(L("修改此地址数值"))

                Button {
                    session.addScanItemToTable(item)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help(L("加入地址表（可锁定与保存）"))

                Button {
                    activeTab = .hex
                    Task { await session.inspectMemory(address: item.address) }
                } label: {
                    Image(systemName: "memorychip")
                        .font(.system(size: 10.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help(L("在十六进制内存查看器中打开"))
            }
            .frame(width: 96, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    // MARK: - Tab 2: 地址表（监控 / 锁定 / 持久化）

    private var addressTableTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    manualLabel = ""
                    manualAddress = ""
                    manualType = session.valueType
                    showManualAddSheet = true
                } label: {
                    Label(L("手动添加地址"), systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if session.frozenCount > 0 {
                    Button(L("全部解锁")) {
                        Task { await session.unfreezeAll() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Spacer()

                Button(L("导入")) { importTablePanel() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                Button(L("导出")) { exportTablePanel() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(session.entries.isEmpty)
            }

            if session.entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "list.bullet.rectangle")
                        .font(.system(size: 26))
                        .foregroundStyle(.secondary)
                    Text(L("地址表为空"))
                        .font(.callout.weight(.medium))
                    Text(L("在「数值扫描」结果中点击 + 加入地址，或点击「手动添加地址」输入十六进制地址 / 模块偏移（如 Game.exe+1A2B）。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            } else {
                VStack(spacing: 8) {
                    ForEach(session.entries) { entry in
                        addressEntryCard(entry)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private func addressEntryCard(_ entry: WineCheatEntry) -> some View {
        let isStatic = entry.moduleOffset != nil && !(entry.moduleOffset ?? "").isEmpty
        let readable = session.liveReadability[entry.id] ?? true

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    Task { await session.toggleFreeze(id: entry.id) }
                } label: {
                    Image(systemName: entry.frozen ? "lock.fill" : "lock.open")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(entry.frozen ? .white : .secondary)
                        .frame(width: 26, height: 26)
                        .background(
                            entry.frozen ? Color.blue : Color.tsumigeyaSurface,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(entry.frozen ? Color.clear : Color.tsumigeyaBorder)
                        )
                }
                .buttonStyle(.plain)
                .help(entry.frozen ? L("已锁定（每 100ms 写回）；点击解锁") : L("锁定当前数值"))

                if editingEntryLabelID == entry.id {
                    TextField(L("备注名"), text: $entryLabelDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5))
                        .onSubmit {
                            session.updateEntryLabel(id: entry.id, label: entryLabelDraft)
                            editingEntryLabelID = nil
                        }
                } else {
                    Text(entry.label)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .onTapGesture {
                            editingEntryLabelID = entry.id
                            entryLabelDraft = entry.label
                        }
                }

                Spacer()

                Text(entry.displayAddress)
                    .font(.system(size: 11, weight: isStatic ? .semibold : .regular, design: .monospaced))
                    .foregroundStyle(isStatic ? .green : .secondary)
                    .textSelection(.enabled)

                Menu(entry.valueType.shortLabel) {
                    ForEach(WineMemoryValueType.orderedForUI) { type in
                        Button(type.displayName) {
                            Task { await session.updateEntryType(id: entry.id, type: type) }
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .font(.caption.monospaced())

                Button {
                    activeTab = .hex
                    Task { await session.inspectMemory(address: entry.displayAddress) }
                } label: {
                    Image(systemName: "memorychip")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help(L("查看附近内存"))

                Button {
                    Task { await session.removeEntry(id: entry.id) }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help(L("移除此条目"))
            }

            HStack(spacing: 8) {
                if editingEntryValueID == entry.id {
                    TextField(L("新数值"), text: $entryValueDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                        .onSubmit {
                            let val = entryValueDraft
                            editingEntryValueID = nil
                            Task { await session.writeEntry(id: entry.id, newValue: val) }
                        }
                    Button(L("写入")) {
                        let val = entryValueDraft
                        editingEntryValueID = nil
                        Task { await session.writeEntry(id: entry.id, newValue: val) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    Button(L("取消")) {
                        editingEntryValueID = nil
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Text(readable ? (entry.value.isEmpty ? "…" : entry.value) : "??")
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundStyle(readable ? .primary : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .onTapGesture {
                            editingEntryValueID = entry.id
                            entryValueDraft = entry.value
                        }

                    Button(L("修改")) {
                        editingEntryValueID = entry.id
                        entryValueDraft = entry.value
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if entry.valueType.isNumeric, let cur = Double(entry.value) {
                        Button("+100") {
                            let next = entry.valueType.isFloat ? String(cur + 100) : String(Int64(cur) + 100)
                            Task { await session.writeEntry(id: entry.id, newValue: next) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("99999") {
                            Task { await session.writeEntry(id: entry.id, newValue: "99999") }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Spacer()
                }
            }
        }
        .padding(11)
        .background(Color.tsumigeyaSurface.opacity(0.45), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(entry.frozen ? Color.blue.opacity(0.45) : Color.tsumigeyaBorder)
        )
    }

    // MARK: - Tab 3: 十六进制内存查看器

    private var hexInspectorTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                TextField(L("输入地址（如 0x140012340 或 Game.exe+1A2B）"), text: $session.dumpAddressInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .onSubmit {
                        Task { await session.refreshDump() }
                    }

                Button(L("读取")) {
                    Task { await session.refreshDump() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!session.isAttached || session.dumpAddressInput.isEmpty)

                Button("-256B") {
                    Task { await session.stepDump(delta: -256) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(session.dumpResult == nil)

                Button("+256B") {
                    Task { await session.stepDump(delta: 256) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(session.dumpResult == nil)
            }

            if session.isLoadingDump {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else if let dump = session.dumpResult {
                let bytes = dump.bytes
                let baseHex = dump.address.replacingOccurrences(of: "0x", with: "").replacingOccurrences(of: "0X", with: "")
                let baseAddr = UInt64(baseHex, radix: 16) ?? 0
                let rows = (bytes.count + 15) / 16

                VStack(alignment: .leading, spacing: 3) {
                    ForEach(0..<rows, id: \.self) { row in
                        let start = row * 16
                        let end = min(start + 16, bytes.count)
                        let slice = bytes[start..<end]
                        let addrStr = String(format: "%012llX", baseAddr + UInt64(start))
                        let hexStr = slice.map { String(format: "%02X", $0) }.joined(separator: " ")
                        let asciiStr = slice.map { b -> String in
                            (0x20...0x7E).contains(b) ? String(UnicodeScalar(b)) : "."
                        }.joined()

                        HStack(spacing: 10) {
                            Text(addrStr)
                                .foregroundStyle(.secondary)
                            Text(hexStr)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(asciiStr)
                                .foregroundStyle(.secondary)
                                .frame(width: 118, alignment: .leading)
                        }
                        .font(.system(size: 11, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(
                            selectedDumpOffset == start ? Color.accentColor.opacity(0.14) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedDumpOffset = start
                        }
                    }
                }
                .padding(8)
                .background(Color.tsumigeyaSurface.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

                if let off = selectedDumpOffset, off + 4 <= bytes.count {
                    let sub = Array(bytes[off..<min(off + 8, bytes.count)])
                    let i32 = sub.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
                    let f32 = sub.withUnsafeBytes { $0.loadUnaligned(as: Float32.self) }
                    let addrHex = String(format: "0x%llX", baseAddr + UInt64(off))
                    HStack(spacing: 12) {
                        Text(addrHex)
                            .font(.caption.weight(.semibold).monospaced())
                        Text("Int32: \(i32)")
                            .font(.caption.monospaced())
                        Text(String(format: "Float: %.4g", f32))
                            .font(.caption.monospaced())
                        Spacer()
                        Button(L("加入地址表 (Int32)")) {
                            Task {
                                await session.addManualEntry(
                                    label: String(format: L("内存 %@"), addrHex),
                                    addressSpec: addrHex,
                                    valueType: .i32
                                )
                                activeTab = .table
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    .padding(8)
                    .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            } else {
                Text(L("输入地址或从扫描结果 / 地址表点击内存图标，即可查看该地址附近 256 字节的实时内存数据（点击任意行可预览 Int32 / Float 数值）。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 20)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    // MARK: - 手动添加地址弹窗

    private var manualAddSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("手动添加地址"))
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text(L("备注名称"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField(L("例如：金币 / HP"), text: $manualLabel)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L("内存地址或模块偏移"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField(L("例如：0x140012340 或 Game.exe+1A2B"), text: $manualAddress)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L("数据类型"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("", selection: $manualType) {
                    ForEach(WineMemoryValueType.orderedForUI) { type in
                        Text(type.displayName).tag(type)
                    }
                }
                .labelsHidden()
            }

            HStack {
                Spacer()
                Button(L("取消")) {
                    showManualAddSheet = false
                }
                .buttonStyle(.bordered)
                Button(L("添加")) {
                    let lbl = manualLabel
                    let addr = manualAddress
                    let vt = manualType
                    showManualAddSheet = false
                    Task {
                        await session.addManualEntry(label: lbl, addressSpec: addr, valueType: vt)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(manualAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    // MARK: - 导入导出

    private func exportTablePanel() {
        guard let data = try? session.exportTableData() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(store.displayTitle(for: session.game))-cheats.json"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try data.write(to: url, options: .atomic)
                session.statusNotice = L("地址表已导出。")
            } catch {
                session.errorMessage = error.localizedDescription
            }
        }
    }

    private func importTablePanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            if let data = try? Data(contentsOf: url) {
                Task { await session.importTableData(data) }
            }
        }
    }

    // MARK: - 文案辅助

    private var valuePlaceholder: String {
        switch session.valueType {
        case .aob:
            return L("例如：48 8B ?? 01 FF")
        case .utf8, .utf16:
            return L("输入要查找的文本")
        default:
            return session.compareMode.needsRange ? L("下限数值") : L("输入数值")
        }
    }

    private func compareModeTitle(_ mode: WineMemoryCompareMode) -> String {
        switch mode {
        case .exact: return L("精确数值")
        case .greater: return L("大于")
        case .less: return L("小于")
        case .between: return L("介于区间")
        case .unknown: return L("未知初始值")
        case .increased: return L("增加了")
        case .increasedBy: return L("增加了指定值")
        case .decreased: return L("减少了")
        case .decreasedBy: return L("减少了指定值")
        case .changed: return L("数值变化")
        case .unchanged: return L("数值未变")
        }
    }
}

private extension WineMemoryValueType {
    var isFloat: Bool { self == .f32 || self == .f64 }
}
