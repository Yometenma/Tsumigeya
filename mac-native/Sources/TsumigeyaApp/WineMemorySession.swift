// Wine 内置内存修改器会话：管理同前缀 Win32 内存助手生命周期、扫描状态、实时刷新与地址表持久化。
import Foundation
import Observation
import TsumigeyaCore

@MainActor
@Observable
final class WineMemorySession {
    enum ConnectionState: Equatable {
        case disconnected
        case connecting
        case connected
    }

    let game: GameRecord
    private weak var store: AppStore?

    var connectionState: ConnectionState = .disconnected
    var errorMessage: String?
    var statusNotice: String?

    var processes: [WineMemoryProcess] = []
    var showSystemProcesses = false
    var attachedProcess: WineMemoryAttachResult?

    // 扫描参数与结果
    var valueType: WineMemoryValueType = .i32
    var compareMode: WineMemoryCompareMode = .exact
    var scanValue = ""
    var scanValue2 = ""
    var hexInput = false
    var alignedScan = true
    var writableOnly = true

    var isScanning = false
    var scanStep = 0
    var totalCount = 0
    var canUndo = false
    var isUnknownSnapshot = false
    var lastDurationMs: Int64?
    var scanResults: [WineMemoryScanItem] = []

    // 地址表（支持持久化与后台冻结）
    var entries: [WineCheatEntry] = []
    var liveReadability: [String: Bool] = [:]

    // 内存十六进制查看器
    var dumpAddressInput = ""
    var dumpResult: WineMemoryDumpResult?
    var isLoadingDump = false

    @ObservationIgnored private var helperProcess: WineMemoryHelperProcess?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var activeToken = UUID()
    @ObservationIgnored private var invalidated = false

    init(game: GameRecord, store: AppStore) {
        self.game = game
        self.store = store
        loadSavedTable()
    }

    var visibleProcesses: [WineMemoryProcess] {
        if showSystemProcesses { return processes }
        let filtered = processes.filter { !$0.isSystem }
        return filtered.isEmpty ? processes : filtered
    }

    var isConnected: Bool { connectionState == .connected && helperProcess != nil }
    var isAttached: Bool { isConnected && attachedProcess != nil }
    var frozenCount: Int { entries.filter(\.frozen).count }

    // MARK: - 连接与进程管理

    func connect() {
        guard !invalidated, connectionState != .connecting else { return }
        guard let store else { return }
        errorMessage = nil
        statusNotice = nil
        connectionState = .connecting
        let token = UUID()
        activeToken = token

        let backend = store.wineBackend(for: game)
        let prefix = store.winePrefixPath(for: game)
        let options = (try? WineRuntime.parseOptions(from: game.gameArgs ?? [:]).get()) ?? WineLaunchOptions()

        Task { [weak self] in
            do {
                let helper = try await WineMemoryHelperLauncher.launch(
                    backend: backend,
                    prefix: prefix,
                    options: options
                )
                guard let self, !self.invalidated, self.activeToken == token else {
                    await helper.stop()
                    return
                }
                self.helperProcess = helper
                self.connectionState = .connected
                await self.refreshProcesses(autoAttach: true)
                self.startPolling()
            } catch {
                guard let self, !self.invalidated, self.activeToken == token else { return }
                self.connectionState = .disconnected
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func disconnect() {
        activeToken = UUID()
        pollTask?.cancel()
        pollTask = nil
        let existing = helperProcess
        helperProcess = nil
        connectionState = .disconnected
        attachedProcess = nil
        processes = []
        resetScanLocalState()
        if let existing {
            Task.detached {
                await existing.stop()
            }
        }
    }

    func invalidate() {
        invalidated = true
        disconnect()
    }

    func refreshProcesses(autoAttach: Bool = false) async {
        guard let client = helperProcess?.client else { return }
        do {
            let list = try await client.processes()
            guard !invalidated else { return }
            processes = list
            if let current = attachedProcess, !list.contains(where: { $0.pid == current.pid }) {
                attachedProcess = nil
                resetScanLocalState()
            }
            if autoAttach, attachedProcess == nil {
                let override = game.gameArgs?["executable"]?.stringValue
                if let preferred = WineMemoryProcessMatcher.preferredProcess(
                    in: list,
                    gamePath: game.gamePath,
                    executableOverride: override
                ) {
                    await attach(pid: preferred.pid)
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func attach(pid: UInt32) async {
        guard let client = helperProcess?.client else { return }
        errorMessage = nil
        do {
            let info = try await client.attach(pid: pid)
            guard !invalidated else { return }
            attachedProcess = info
            resetScanLocalState()
            await refreshEntries()
            await syncFreezesToHelper()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - 扫描操作

    func onValueTypeChanged() {
        let allowed = scanStep == 0
            ? WineMemoryCompareMode.firstScanOptions(for: valueType)
            : WineMemoryCompareMode.nextScanOptions
        if !allowed.contains(compareMode) {
            compareMode = .exact
        }
        if !valueType.supportsHexInput {
            hexInput = false
        }
    }

    func performFirstScan() async {
        guard let client = helperProcess?.client, isAttached else { return }
        errorMessage = nil
        statusNotice = nil
        isScanning = true
        defer { isScanning = false }
        do {
            let resp = try await client.scanFirst(
                valueType: valueType,
                compare: compareMode,
                value: scanValue,
                value2: scanValue2,
                hex: hexInput && valueType.supportsHexInput,
                aligned: alignedScan,
                writableOnly: writableOnly
            )
            applyScanResponse(resp)
            if compareMode == .unknown {
                compareMode = .changed
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func performNextScan() async {
        guard let client = helperProcess?.client, isAttached, scanStep > 0 else { return }
        errorMessage = nil
        statusNotice = nil
        isScanning = true
        defer { isScanning = false }
        do {
            let resp = try await client.scanNext(
                compare: compareMode,
                value: scanValue,
                value2: scanValue2,
                hex: hexInput && valueType.supportsHexInput
            )
            applyScanResponse(resp)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func undoScan() async {
        guard let client = helperProcess?.client, canUndo else { return }
        errorMessage = nil
        isScanning = true
        defer { isScanning = false }
        do {
            let resp = try await client.scanUndo()
            applyScanResponse(resp)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func resetScan() async {
        errorMessage = nil
        statusNotice = nil
        if let client = helperProcess?.client {
            try? await client.scanReset()
        }
        resetScanLocalState()
    }

    private func applyScanResponse(_ resp: WineMemoryScanResponse) {
        totalCount = resp.totalCount
        scanStep = resp.step
        canUndo = resp.canUndo
        isUnknownSnapshot = resp.isUnknown
        lastDurationMs = resp.durationMs
        scanResults = resp.results
    }

    private func resetScanLocalState() {
        scanStep = 0
        totalCount = 0
        canUndo = false
        isUnknownSnapshot = false
        lastDurationMs = nil
        scanResults = []
        if !WineMemoryCompareMode.firstScanOptions(for: valueType).contains(compareMode) {
            compareMode = .exact
        }
    }

    // MARK: - 内存写入与批量操作

    func writeScanItem(_ item: WineMemoryScanItem, newValue: String) async {
        guard let client = helperProcess?.client else { return }
        errorMessage = nil
        do {
            let res = try await client.writeMemory(
                address: item.address,
                moduleOffset: item.moduleOffset,
                valueType: item.valueType,
                value: newValue,
                hex: hexInput && item.valueType.supportsHexInput
            )
            if let firstErr = res.failures?.first {
                errorMessage = firstErr
            } else {
                await refreshScanResultsLive()
                await refreshEntries()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func writeAllScanResults(newValue: String) async {
        guard let client = helperProcess?.client, !scanResults.isEmpty else { return }
        errorMessage = nil
        let targets = scanResults.map {
            ($0.address, $0.moduleOffset, $0.valueType, newValue, hexInput && $0.valueType.supportsHexInput)
        }
        do {
            let res = try await client.writeBatch(targets)
            statusNotice = String(format: L("已批量写入 %lld 个地址。"), res.written)
            if let firstErr = res.failures?.first, res.written == 0 {
                errorMessage = firstErr
            }
            await refreshScanResultsLive()
            await refreshEntries()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - 地址表管理与持久化

    func addScanItemToTable(_ item: WineMemoryScanItem) {
        if entries.contains(where: { $0.address.caseInsensitiveCompare(item.address) == .orderedSame && $0.valueType == item.valueType }) {
            statusNotice = L("该地址已在地址表中。")
            return
        }
        let label = String(format: L("数值 #%lld"), entries.count + 1)
        entries.append(WineCheatEntry(
            label: label,
            address: item.address,
            moduleOffset: item.moduleOffset,
            valueType: item.valueType,
            value: item.value,
            frozen: false
        ))
        saveTable()
        statusNotice = String(format: L("已添加到地址表：%@"), item.displayAddress)
    }

    func addManualEntry(label: String, addressSpec: String, valueType: WineMemoryValueType) async {
        let trimmed = addressSpec.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = L("请输入有效的内存地址或「模块名+偏移」。")
            return
        }
        let isModuleSpec = trimmed.contains("+")
        let entry = WineCheatEntry(
            label: label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? String(format: L("地址 #%lld"), entries.count + 1)
                : label.trimmingCharacters(in: .whitespacesAndNewlines),
            address: isModuleSpec ? "" : trimmed,
            moduleOffset: isModuleSpec ? trimmed : nil,
            valueType: valueType,
            value: "",
            frozen: false
        )
        entries.append(entry)
        saveTable()
        await refreshEntries()
    }

    func updateEntryLabel(id: String, label: String) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[idx].label = label
        saveTable()
    }

    func updateEntryType(id: String, type: WineMemoryValueType) async {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[idx].valueType = type
        saveTable()
        await refreshEntries()
        if entries[idx].frozen {
            await syncFreezesToHelper()
        }
    }

    func writeEntry(id: String, newValue: String) async {
        guard let idx = entries.firstIndex(where: { $0.id == id }),
              let client = helperProcess?.client else { return }
        errorMessage = nil
        let entry = entries[idx]
        do {
            let res = try await client.writeMemory(
                address: entry.address,
                moduleOffset: entry.moduleOffset,
                valueType: entry.valueType,
                value: newValue
            )
            if let firstErr = res.failures?.first {
                errorMessage = firstErr
                return
            }
            entries[idx].value = newValue
            saveTable()
            if entries[idx].frozen {
                await syncFreezesToHelper()
            }
            await refreshEntries()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggleFreeze(id: String) async {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[idx].frozen.toggle()
        saveTable()
        await syncFreezesToHelper()
    }

    func unfreezeAll() async {
        for idx in entries.indices {
            entries[idx].frozen = false
        }
        saveTable()
        await syncFreezesToHelper()
    }

    func removeEntry(id: String) async {
        entries.removeAll { $0.id == id }
        liveReadability.removeValue(forKey: id)
        saveTable()
        await syncFreezesToHelper()
    }

    func exportTableData() throws -> Data {
        try WineCheatTableStore.exportData(WineCheatTable(gameID: game.id, entries: entries))
    }

    func importTableData(_ data: Data) async {
        do {
            let imported = try WineCheatTableStore.importData(data, gameID: game.id)
            entries = imported.entries
            saveTable()
            await refreshEntries()
            await syncFreezesToHelper()
            statusNotice = String(format: L("已导入 %lld 条地址记录。"), entries.count)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadSavedTable() {
        guard let dataDir = store?.dataDir, !dataDir.isEmpty else { return }
        if let table = try? WineCheatTableStore.load(dataDir: dataDir, gameID: game.id) {
            entries = table.entries
        }
    }

    private func saveTable() {
        guard let dataDir = store?.dataDir, !dataDir.isEmpty else { return }
        try? WineCheatTableStore.save(WineCheatTable(gameID: game.id, entries: entries), dataDir: dataDir)
    }

    private func syncFreezesToHelper() async {
        guard let client = helperProcess?.client, isAttached else { return }
        _ = try? await client.syncFreezes(entries)
    }

    // MARK: - 十六进制内存查看器

    func inspectMemory(address: String) async {
        dumpAddressInput = address
        await refreshDump()
    }

    func refreshDump() async {
        guard let client = helperProcess?.client, isAttached else { return }
        let target = dumpAddressInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        errorMessage = nil
        isLoadingDump = true
        defer { isLoadingDump = false }
        do {
            let isMod = target.contains("+")
            dumpResult = try await client.dumpMemory(
                address: isMod ? "" : target,
                moduleOffset: isMod ? target : nil,
                size: 256
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func stepDump(delta: Int64) async {
        guard let currentHex = dumpResult?.address else { return }
        let clean = currentHex.replacingOccurrences(of: "0x", with: "").replacingOccurrences(of: "0X", with: "")
        guard let base = UInt64(clean, radix: 16) else { return }
        let next: UInt64
        if delta < 0 {
            let sub = UInt64(-delta)
            next = base > sub ? base - sub : 0
        } else {
            next = base &+ UInt64(delta)
        }
        dumpAddressInput = String(format: "0x%llX", next)
        await refreshDump()
    }

    // MARK: - 后台定时刷新与心跳

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !self.invalidated, !Task.isCancelled else { return }
                await self.pollTick()
            }
        }
    }

    private func pollTick() async {
        guard let client = helperProcess?.client else { return }
        do {
            let health = try await client.health()
            guard !invalidated else { return }
            if attachedProcess != nil && health.attachedPid == 0 {
                attachedProcess = nil
                resetScanLocalState()
                statusNotice = L("目标游戏进程已退出，请重新启动游戏后刷新进程。")
                return
            }
            if isAttached {
                await refreshEntries()
                if !isScanning && scanStep > 0 && !scanResults.isEmpty {
                    await refreshScanResultsLive()
                }
            }
        } catch {
            if !invalidated {
                disconnect()
                errorMessage = L("与 Windows 内存助手的连接已断开。")
            }
        }
    }

    private func refreshEntries() async {
        guard let client = helperProcess?.client, isAttached, !entries.isEmpty else { return }
        guard let updated = try? await client.readMemory(entries) else { return }
        let byID = Dictionary(uniqueKeysWithValues: updated.map { ($0.id, $0) })
        for idx in entries.indices {
            let id = entries[idx].id
            if let r = byID[id] {
                liveReadability[id] = r.readable
                if r.readable {
                    entries[idx].address = r.address
                    if let mod = r.moduleOffset, !mod.isEmpty {
                        entries[idx].moduleOffset = mod
                    }
                    if !entries[idx].frozen {
                        entries[idx].value = r.value
                    }
                }
            }
        }
    }

    private func refreshScanResultsLive() async {
        guard let client = helperProcess?.client, isAttached else { return }
        if let resp = try? await client.scanResults() {
            scanResults = resp.results
            totalCount = resp.totalCount
        }
    }
}
