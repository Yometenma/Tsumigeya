// 启动自检弹窗：以通俗状态卡片向玩家说明游戏能否正常启动与缺失项，
// 将二进制路径、工作目录与命令行参数等技术细节收入折叠区按需查看。
import SwiftUI
import TsumigeyaCore

struct LaunchDiagnosticsView: View {
    let game: GameRecord
    var onManageEngines: (() -> Void)?
    @Environment(AppStore.self) private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var diagnosis: LaunchDiagnosis?
    @State private var checkedAt = Date()
    @State private var showTechnicalPlan = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            Group {
                if let diagnosis {
                    diagnosisContent(diagnosis)
                } else {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(L("正在检查启动条件…"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Divider()
            footer
        }
        .frame(width: 680, height: 560)
        .background(Color.tsumigeyaCanvas)
        .onAppear { check() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.tsumigeyaSurface)
                    .frame(width: 34, height: 34)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.tsumigeyaBorder)
                    )
                Image(systemName: "stethoscope")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(L("启动自检"))
                    .font(.system(size: 15, weight: .semibold))
                Text(store.displayTitle(for: game))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text(checkedAt, style: .time)
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(Color.tsumigeyaTopBar)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button(L("关闭")) {
                dismiss()
            }
            .buttonStyle(.bordered)
            .keyboardShortcut(.cancelAction)

            Spacer()

            if let diagnosis,
               game.gameEngine == "wine",
               diagnosis.items.contains(where: { $0.id == "wine-last-log" }) {
                Button(L("查看日志")) {
                    store.revealWineLastLaunchLog(for: game)
                }
                .buttonStyle(.bordered)
            }

            if let diagnosis,
               diagnosis.items.contains(where: { $0.id == "runtime-binary" && $0.level == .blocking }),
               let onManageEngines {
                Button(L("管理引擎")) {
                    dismiss()
                    onManageEngines()
                }
                .buttonStyle(.bordered)
            }

            Button {
                check()
            } label: {
                Label(L("重新检查"), systemImage: "arrow.clockwise")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.tsumigeyaPrimaryLabel)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6)
                    .background(Color.tsumigeyaPrimaryFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private func diagnosisContent(_ diagnosis: LaunchDiagnosis) -> some View {
        let blocking = diagnosis.items.filter { $0.level == .blocking }
        let warnings = diagnosis.items.filter { $0.level == .notice && $0.action != nil }
        let engineName = EngineRegistry.find(folder: diagnosis.engine)?.name ?? diagnosis.engine

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                summaryBanner(
                    ready: diagnosis.isReady,
                    blockingCount: blocking.count,
                    warningCount: warnings.count,
                    engineName: engineName
                )

                VStack(spacing: 0) {
                    ForEach(Array(diagnosis.items.enumerated()), id: \.element.id) { idx, item in
                        if idx > 0 { Divider().padding(.leading, 42) }
                        itemRow(item)
                    }
                }
                .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))

                if let plan = diagnosis.plan {
                    technicalPlanDisclosure(plan)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func summaryBanner(ready: Bool, blockingCount: Int, warningCount: Int, engineName: String) -> some View {
        let hasWarnings = ready && warningCount > 0
        let accent: Color = !ready ? .orange : (hasWarnings ? .yellow : .green)
        let symbol = !ready
            ? "exclamationmark.triangle.fill"
            : (hasWarnings ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
        let headline: String = {
            if !ready { return String(format: L("发现 %@ 项需要处理的问题"), "\(blockingCount)") }
            if hasWarnings { return String(format: L("可以启动，但有 %lld 项健康提醒"), Int64(warningCount)) }
            return L("一切就绪，可以正常启动")
        }()
        let subtitle: String = {
            if !ready { return L("请根据下方提示逐项处理后再尝试启动游戏。") }
            if hasWarnings { return L("游戏可以尝试启动，但目录中检测到可能影响显示的隐患，建议先查看下方提醒。") }
            return L("游戏目录与运行组件均已通过检查，可直接开始游玩。")
        }()

        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(accent.opacity(0.14))
                    .frame(width: 36, height: 36)
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(accent)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(headline)
                    .font(.system(size: 14.5, weight: .semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Text(engineName)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.tsumigeyaSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.tsumigeyaBorder))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private func itemRow(_ item: LaunchDiagnosticItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon(for: item.level))
                .font(.system(size: 14))
                .foregroundStyle(color(for: item.level))
                .frame(width: 18)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                Text(formatDetail(item.detail))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let action = item.action {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "lightbulb")
                            .font(.caption2)
                            .padding(.top, 1)
                        Text(String(format: L("建议：%@"), "\(action)"))
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(item.level == .blocking ? .orange : .secondary)
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func technicalPlanDisclosure(_ plan: LaunchPlanPreview) -> some View {
        DisclosureGroup(
            isExpanded: $showTechnicalPlan,
            content: {
                VStack(alignment: .leading, spacing: 8) {
                    technicalRow(label: L("运行时"), value: (plan.binary as NSString).abbreviatingWithTildeInPath)
                    if let cwd = plan.workingDirectory {
                        technicalRow(label: L("工作目录"), value: (cwd as NSString).abbreviatingWithTildeInPath)
                    }
                    technicalRow(
                        label: L("启动参数"),
                        value: plan.arguments.isEmpty ? L("无") : plan.arguments.joined(separator: "  ")
                    )
                }
                .padding(.top, 10)
            },
            label: {
                Text(L("查看技术细节（启动命令与路径）"))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        )
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.tsumigeyaCardStroke, lineWidth: 1))
    }

    private func technicalRow(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func formatDetail(_ detail: String) -> String {
        if detail.hasPrefix("/") {
            return (detail as NSString).abbreviatingWithTildeInPath
        }
        return detail
    }

    private func icon(for level: LaunchDiagnosticLevel) -> String {
        switch level {
        case .good: return "checkmark.circle.fill"
        case .notice: return "info.circle.fill"
        case .blocking: return "xmark.circle.fill"
        }
    }

    private func color(for level: LaunchDiagnosticLevel) -> Color {
        switch level {
        case .good: return .green
        case .notice: return .secondary
        case .blocking: return .orange
        }
    }

    private func check() {
        diagnosis = nil
        checkedAt = Date()
        diagnosis = store.diagnoseLaunch(game: game)
    }
}
