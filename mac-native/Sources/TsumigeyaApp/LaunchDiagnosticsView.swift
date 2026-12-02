import SwiftUI
import TsumigeyaCore

struct LaunchDiagnosticsView: View {
    let game: GameRecord
    var onManageEngines: (() -> Void)?
    @Environment(AppStore.self) private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var diagnosis: LaunchDiagnosis?
    @State private var checkedAt = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Divider()
            if let diagnosis {
                diagnosisContent(diagnosis)
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(L("正在检查启动条件…")).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack {
                Button {
                    dismiss()
                } label: {
                    Text(L("关闭"))
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
                Spacer()
                if let diagnosis, diagnosis.items.contains(where: { $0.id == "runtime-binary" && $0.level == .blocking }),
                   let onManageEngines {
                    Button {
                        // 先关掉诊断再切页：否则弹窗留在新页面上，看着像切页失败。
                        dismiss()
                        onManageEngines()
                    } label: {
                        Text(L("管理引擎"))
                    }
                    .buttonStyle(.bordered)
                }
                Button {
                    check()
                } label: {
                    Text(L("重新检查"))
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 720, height: 590)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { check() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "stethoscope")
                .foregroundStyle(Color.tsumigeyaAccent)
            Text(L("启动诊断"))
                .font(.title2.weight(.semibold))
            Text(game.gameTitle)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Text(checkedAt, style: .time)
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder
    private func diagnosisContent(_ diagnosis: LaunchDiagnosis) -> some View {
        let blocking = diagnosis.items.filter { $0.level == .blocking }
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: diagnosis.isReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(diagnosis.isReady ? .green : .orange)
                Text(diagnosis.isReady ? L("启动条件看起来正常") : String(format: L("发现 %@ 项需要处理的问题"), "\(blocking.count)"))
                    .font(.headline)
                Spacer()
                Text(EngineRegistry.find(folder: diagnosis.engine)?.name ?? diagnosis.engine)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(diagnosis.items) { item in
                        itemRow(item)
                    }
                    if let plan = diagnosis.plan {
                        planSection(plan)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func itemRow(_ item: LaunchDiagnosticItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon(for: item.level))
                .foregroundStyle(color(for: item.level))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.callout.weight(.medium))
                Text(item.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let action = item.action {
                    Text(String(format: L("建议：%@"), "\(action)"))
                        .font(.caption)
                        .foregroundStyle(item.level == .blocking ? .orange : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
    }

    private func planSection(_ plan: LaunchPlanPreview) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L("本次启动计划")).font(.callout.weight(.medium))
            Text(String(format: L("运行时：%@"), "\(plan.binary)"))
            if let cwd = plan.workingDirectory { Text(String(format: L("工作目录：%@"), "\(cwd)")) }
            Text(plan.arguments.isEmpty ? L("参数：无") : String(format: L("参数：%@"), "\(plan.arguments.joined(separator: "  "))"))
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .textSelection(.enabled)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.tsumigeyaAccent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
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
        case .notice: return .blue
        case .blocking: return .orange
        }
    }

    private func check() {
        diagnosis = nil
        checkedAt = Date()
        diagnosis = store.diagnoseLaunch(game: game)
    }
}
