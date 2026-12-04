import SwiftUI
import Testing
@testable import TsumigeyaApp
@testable import TsumigeyaCore

@Suite("编辑页参数控件")
@MainActor
struct EngineArgRowTests {
    private final class Draft {
        var value: JSONValue?
    }

    @Test("开关从草稿读取，写回后立即可读，清空才回落默认值")
    func booleanBindingRoundTrips() {
        for defaultValue in [false, true] {
            let draft = Draft()
            let row = EngineArgRow(
                name: "vsync",
                def: GameArgDef(type: "boolean", defaultValue: .bool(defaultValue)),
                engine: "mkxpz",
                value: Binding(get: { draft.value }, set: { draft.value = $0 }),
                availableVersions: [])
            #expect(row.control == .boolean)
            let binding = row.booleanBinding
            #expect(binding.wrappedValue == defaultValue)
            for selected in [!defaultValue, defaultValue] {
                binding.wrappedValue = selected
                #expect(draft.value == .bool(selected))
                #expect(binding.wrappedValue == selected)
            }
            // 外部更新也必须反映在现有控件绑定上。
            draft.value = .bool(!defaultValue)
            #expect(binding.wrappedValue == !defaultValue)
            draft.value = nil
            #expect(binding.wrappedValue == defaultValue)
        }
    }

    @Test("实际行控件使用引擎专用选项和可用版本，而非退回普通文本框")
    func controlsUseEngineAndVersionContext() {
        let row = EngineArgRow(
            name: "rgssVersion", def: GameArgDef(type: "text"), engine: "mkxpz",
            value: .constant(nil), availableVersions: [])
        #expect(row.control == .dropdown(["0", "1", "2", "3"]))
        let versions = ["v0.106.1", "v0.107.0"]
        let versionRow = EngineArgRow(
            name: "version", def: GameArgDef(type: "multi-version"), engine: "nwjs",
            value: .constant(nil), availableVersions: versions)
        #expect(versionRow.control == .multiVersion(versions))
    }

    /// 控件与 Core 必须用同一套判据：布尔取值两侧各写一份时，「界面显示的开关」与「实际写进 gameArgs 的值」会分叉。
    /// 两侧都按「显式值优先、否则回落 schema 的 default、再否则 false」，这条测试把三条分支逐一钉住。
    @Test("控件布尔值与 Core 判据一致")
    func rowBooleanMatchesCoreSemantics() {
        let cases: [(draft: JSONValue?, fallback: JSONValue?)] = [
            (.bool(true), .bool(false)),
            (.bool(false), .bool(true)),
            (nil, .bool(true)),
            (nil, .bool(false)),
            (nil, nil),
        ]
        for item in cases {
            let def = GameArgDef(type: "boolean", defaultValue: item.fallback)
            let row = EngineArgRow(
                name: "vsync", def: def, engine: "mkxpz",
                value: .constant(item.draft), availableVersions: [])
            let coreArgs: [String: JSONValue] = item.draft.map { ["vsync": $0] } ?? [:]
            #expect(row.booleanBinding.wrappedValue
                    == EngineArgs.booleanValue(for: "vsync", in: coreArgs, schema: def),
                    "草稿=\(String(describing: item.draft)) default=\(String(describing: item.fallback)) 时控件与 Core 不一致")
        }
    }

    /// 数组参数必须可编辑，且按行解析：`RTP`（mkxp-z 额外归档目录）与 `arguments`（Wine 启动参数）都会被启动流程读走。
    /// 每行一项而不是逗号分隔，因为路径里可能有空格与逗号。
    @Test("数组参数按行编辑，空行与首尾空白被丢弃")
    func arrayBindingRoundTrips() {
        let draft = Draft()
        let row = EngineArgRow(
            name: "RTP", def: GameArgDef(type: "array", defaultValue: .array([])),
            engine: "mkxpz",
            value: Binding(get: { draft.value }, set: { draft.value = $0 }),
            availableVersions: [])
        #expect(row.control == .array)

        let binding = row.arrayTextBinding
        // 默认空数组 → 空白文本
        #expect(binding.wrappedValue == "")

        binding.wrappedValue = "  /a/b  \n\n/c d/e\n   \n"
        #expect(draft.value == .array([.string("/a/b"), .string("/c d/e")]))
        // 写回后再读，形状保持（已裁剪）
        #expect(binding.wrappedValue == "/a/b\n/c d/e")

        // 全空 → 回到 nil（表示「不额外添加」，而不是空数组占位）
        binding.wrappedValue = "   \n\n"
        #expect(draft.value == nil)
        #expect(binding.wrappedValue == "")

        // 外部写入也要反映到现有绑定上
        draft.value = .array([.string("/x")])
        #expect(binding.wrappedValue == "/x")
    }

    @Test("多版本参数值为空字符串时回落到最新已装版本，不显示空白")
    func multiVersionEmptyStringFallsBackToLatest() {
        let draft = Draft()
        draft.value = .string("")
        let versions = ["v0.90.0", "v0.106.1"]
        let row = EngineArgRow(
            name: "version",
            def: GameArgDef(type: "multi-version", defaultValue: .string("")),
            engine: "nwjs",
            value: Binding(get: { draft.value }, set: { draft.value = $0 }),
            availableVersions: versions)
        #expect(row.multiVersionBinding(versions: versions).wrappedValue == "v0.106.1")
        row.multiVersionBinding(versions: versions).wrappedValue = "v0.90.0"
        #expect(draft.value == .string("v0.90.0"))
        #expect(row.multiVersionBinding(versions: versions).wrappedValue == "v0.90.0")
    }
}
