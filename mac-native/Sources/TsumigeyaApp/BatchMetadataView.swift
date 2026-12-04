// 批量补全作品信息弹窗：卡片化展示待处理队列、实时进度与状态筛选，
// 明确区分「自动保存成功」「需手动确认」「失败重试」三类结果，支持一键连续核对。
import SwiftUI
import TsumigeyaCore

struct BatchMetadataView: View {
    @Environment(AppStore.self) private var store: AppStore

    enum StatusFilter: String, CaseIterable, Identifiable {
        case all, needsConfirmation, failed, saved, pending
        var id: String { rawValue }
    }

    @State private var statusFilter: StatusFilter = .all

    private var totalCount: Int { store.batchMetaItems.count }
    private var savedCount: Int { store.batchMetaItems.filter { $0.state == .saved }.count }
    private var failedCount: Int { store.batchMetaItems.filter { $0.state == .failed }.count }
    private var waitingCount: Int { store.batchMetaItems.filter { $0.state == .pending }.count }
    private var confirmationCount: Int { store.batchMetaItems.filter { $0.state == .needsConfirmation }.count }
    private var processedCount: Int {
        store.batchMetaItems.filter { $0.state != .pending && $0.state != .running }.count
    }

    private var visibleItems: [BatchMetaItem] {
        switch statusFilter {
        case .all: return store.batchMetaItems
        case .needsConfirmation: return store.batchMetaItems.filter { $0.state == .needsConfirmation }
        case .failed: return store.batchMetaItems.filter { $0.state == .failed }
        case .saved: return store.batchMetaItems.filter { $0.state == .saved }
        case .pending: return store.batchMetaItems.filter { $0.state == .pending }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            Divider()

            VStack(alignment: .leading, spacing: 12) {
                toolbarCard

                if store.batchMetaRunning {
                    runningProgressCard
                }

                filterBar
                itemList
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()
            footerBar
        }
        .frame(width: 800, height: 650)
        .background(Color.tsumigeyaCanvas)
        .onAppear {
            if store.batchMetaItems.isEmpty {
                store.prepareBatchMeta(refreshAssociated: store.batchMetaRefreshAssociated)
            }
        }
        .onDisappear { store.cancelBatchMeta() }
        .sheet(isPresented: Binding(
            get: { store.manualRJFor != nil },
            set: { if !$0 { store.closeManualRJ() } }
        )) {
            if let id = store.manualRJFor {
                ManualRJSheet(gameId: id).environment(store)
            }
        }
    }

    // MARK: - 顶栏与控制卡

    private var headerBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(Color.tsumigeyaSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.tsumigeyaBorder))

            VStack(alignment: .leading, spacing: 2) {
                Text(L("批量补全作品信息"))
                    .font(.system(size: 15.5, weight: .bold))
                Text(L("含唯一编号的作品会自动抓取并保存；按名称搜索到的候选需由你预览确认。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 10)

            Button(L("关闭")) { store.closeBatchMeta() }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(Color.tsumigeyaTopBar)
    }

    private var toolbarCard: some View {
        HStack(spacing: 12) {
            Text(L("补全范围"))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            Picker(L("处理方式"), selection: Binding(
                get: { store.batchMetaRefreshAssociated },
                set: { store.prepareBatchMeta(refreshAssociated: $0) }
            )) {
                Text(L("仅补全未关联游戏")).tag(false)
                Text(L("补全并刷新已有信息")).tag(true)
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 190)
            .disabled(store.batchMetaRunning)

            Spacer()

            Button {
                store.prepareBatchMeta(refreshAssociated: store.batchMetaRefreshAssociated)
            } label: {
                Label(L("重新准备列表"), systemImage: "arrow.clockwise")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.batchMetaRunning)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private var runningProgressCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L("正在逐项抓取作品资料（自动间隔至少 0.8 秒以避免限流）…"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer()
                Text("\(processedCount) / \(totalCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: Double(processedCount), total: Double(max(totalCount, 1)))
                .progressViewStyle(.linear)
        }
        .padding(12)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    // MARK: - 状态筛选条

    private var filterBar: some View {
        HStack(spacing: 8) {
            filterChip(.all, title: String(format: L("全部 %@"), "\(totalCount)"), dot: nil)
            filterChip(.needsConfirmation, title: String(format: L("待确认 %@"), "\(confirmationCount)"),
                       dot: confirmationCount > 0 ? .orange : nil)
            filterChip(.failed, title: String(format: L("失败 %@"), "\(failedCount)"),
                       dot: failedCount > 0 ? .red : nil)
            filterChip(.saved, title: String(format: L("已保存 %@"), "\(savedCount)"),
                       dot: savedCount > 0 ? .green : nil)
            filterChip(.pending, title: String(format: L("等待 %@"), "\(waitingCount)"), dot: nil)
            Spacer()
        }
    }

    private func filterChip(_ filter: StatusFilter, title: String, dot: Color?) -> some View {
        let active = statusFilter == filter
        return Button {
            withAnimation(.easeInOut(duration: 0.14)) {
                statusFilter = filter
            }
        } label: {
            HStack(spacing: 5) {
                if let dot, !active {
                    Circle().fill(dot).frame(width: 5.5, height: 5.5)
                }
                Text(title)
                    .font(.caption.weight(active ? .semibold : .medium).monospacedDigit())
            }
            .foregroundStyle(active ? Color.tsumigeyaPrimaryLabel : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                active ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface,
                in: Capsule()
            )
            .overlay(Capsule().strokeBorder(active ? Color.clear : Color.tsumigeyaBorder))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 任务队列列表

    private var itemList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if visibleItems.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: store.batchMetaItems.isEmpty ? "checkmark.seal" : "line.3.horizontal.decrease.circle")
                            .font(.system(size: 24))
                            .foregroundStyle(.secondary)
                        Text(store.batchMetaItems.isEmpty
                             ? L("当前筛选范围的游戏都已有作品资料。可切换「补全并刷新已有信息」，或调整游戏库筛选后再来。")
                             : L("当前状态筛选下没有条目。"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 440)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                    .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
                } else {
                    ForEach(visibleItems) { item in
                        itemRow(item)
                    }
                }
            }
            .padding(.bottom, 4)
        }
    }

    private func itemRow(_ item: BatchMetaItem) -> some View {
        HStack(alignment: .center, spacing: 12) {
            stateIcon(for: item.state)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(store.displayTitle(for: item.game))
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    statePill(for: item.state)
                }

                if let message = item.message, !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
            }

            Spacer(minLength: 8)

            if item.state == .needsConfirmation || item.state == .failed {
                Button(L("查找并确认")) {
                    store.beginManualRJ(gameId: item.id, autoSearch: true)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .disabled(store.batchMetaRunning || store.game(id: item.id) != item.game)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    @ViewBuilder
    private func stateIcon(for state: BatchMetaItem.State) -> some View {
        switch state {
        case .running:
            ProgressView().controlSize(.small).frame(width: 24, height: 24)
        case .saved:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(.green)
                .frame(width: 24, height: 24)
        case .needsConfirmation:
            Image(systemName: "questionmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(.orange)
                .frame(width: 24, height: 24)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15))
                .foregroundStyle(.red)
                .frame(width: 24, height: 24)
        case .pending:
            Image(systemName: "clock")
                .font(.system(size: 14))
                .foregroundStyle(.tertiary)
                .frame(width: 24, height: 24)
        case .skipped:
            Image(systemName: "minus.circle")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
        }
    }

    private func statePill(for state: BatchMetaItem.State) -> some View {
        let tint: Color = switch state {
        case .saved: .green
        case .needsConfirmation: .orange
        case .failed: .red
        case .running: .primary
        case .pending, .skipped: .secondary
        }
        let bg: Color = switch state {
        case .saved: Color.green.opacity(0.12)
        case .needsConfirmation: Color.orange.opacity(0.12)
        case .failed: Color.red.opacity(0.12)
        case .running, .pending, .skipped: Color.tsumigeyaSurface
        }
        return Text(state.title)
            .font(.caption2.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(bg, in: Capsule())
    }

    // MARK: - 底部主操作栏

    private var footerBar: some View {
        HStack(spacing: 10) {
            if store.batchMetaRunning {
                Button(L("暂停任务")) { store.cancelBatchMeta() }
                    .buttonStyle(.bordered)
            } else {
                let canStart = waitingCount > 0
                Button {
                    store.startBatchMeta()
                } label: {
                    Label(savedCount == 0 ? L("开始补全") : L("继续补全"), systemImage: "play.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(canStart ? Color.tsumigeyaPrimaryLabel : Color.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(
                            canStart ? Color.tsumigeyaPrimaryFill : Color.tsumigeyaSurface,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(canStart ? Color.clear : Color.tsumigeyaBorder)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canStart)

                Button(L("重试失败项")) { store.startBatchMeta(retryFailures: true) }
                    .buttonStyle(.bordered)
                    .disabled(failedCount == 0)

                if confirmationCount > 0 {
                    Button {
                        let ids = store.batchMetaItems
                            .filter { $0.state == .needsConfirmation }
                            .map(\.id)
                        store.beginBatchManualRJQueue(gameIds: ids)
                    } label: {
                        Label(String(format: L("连续核对待确认（%@）"), "\(confirmationCount)"),
                              systemImage: "checklist")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                }
            }

            Spacer(minLength: 8)

            Text(L("按作品类型自动归类并保留手动调整；不改游戏名与存档。"))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}
