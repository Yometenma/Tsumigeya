// 引擎参数的类型与渲染判据。全屏等能力只接引擎已有开关，不另造语义。
// manifest 里出现的控件类型：`boolean` 开关；`text` / `string` 单行文本；`int` 整数；
// `float` 小数；`dropdown` 下拉（固定选项）；`select` 下拉（选项来自别处，如版本列表）；
// `multi-version` 多个版本可选（nwjs 专用）；
// `array` 字符串列表（RTP 路径、fontSub、preloadScript）。
// 把类型判定抽成纯函数，是因为判据写错不会崩溃，
// 只会让某个参数在界面上消失、或控件类型不对改不了，用户会以为「这个引擎没这个参数」，
// 只有单测能抓。
// 未知类型必须显式回落而不是静默跳过：宁可画成一个无法编辑的只读行，
// 也不要让它悄悄消失——只读行至少告诉用户「有这个东西，只是这里改不了」。
import Foundation

public enum EngineArgs {

    /// 参数在界面上用什么控件。
    public enum Control: Sendable, Equatable {
        case boolean
        case text
        case integer
        case float
        /// 固定选项下拉（选项在 schema 的 `options` 里）。
        case dropdown([String])
        /// 多版本下拉（nwjs 专用，选项来自磁盘上真实存在的版本目录）。
        case multiVersion([String])
        /// 字符串列表（RTP 路径 / fontSub / preloadScript）。
        case array
        /// schema 里写了个不认识的 type。
        /// 显式画成只读行，不静默跳过（跳过会让用户以为参数不存在）。
        case unsupported(type: String?)
    }

    /// 根据 schema 定义一个参数的控件类型。
    ///
    /// - Parameters:
    ///   - def: manifest 里的参数定义
    ///   - engine: 引擎 folder（查内置选项表要用）
    ///   - key: 参数名（查内置选项表要用）
    ///   - availableVersions: `multi-version` 类型的可选值（从磁盘扫出来的）
    public static func control(
        for def: GameArgDef,
        engine: String = "",
        key: String = "",
        availableVersions: [String] = []
    ) -> Control {
        if let options = EngineArgsOptions.options(engine: engine, key: key) {
            return .dropdown(options.map(\.value))
        }

        switch def.type {
        case "boolean":
            return .boolean
        case "text", "string":
            return .text
        case "int":
            // `int` 类型没有内置选项表时就是自由整数（如 `defScreenW` 窗口宽度），
            // 不能强行套下拉。
            return .integer
        case "float":
            return .float
        case "dropdown":
            // 选项从 `def.options` 取；schema 没给选项时回落成 text，
            // 否则会画出一个有下拉但没有选项的控件（点了没东西可选，比不能改更糟）。
            let opts = def.options ?? []
            return opts.isEmpty ? .text : .dropdown(opts)
        case "select":
            // select 与 dropdown 的区别：选项来自外部（版本列表）
            return availableVersions.isEmpty
                ? .unsupported(type: L10n.string("select（选项来源为空）"))
                : .dropdown(availableVersions)
        case "multi-version":
            return .multiVersion(availableVersions)
        case "array":
            return .array
        default:
            // 未知类型 → 只读行，不跳过
            return .unsupported(type: def.type)
        }
    }

    /// 参数当前的值（从游戏的 gameArgs 取，缺失时用 schema 默认值）。
    /// 不能只读 gameArgs：用户没设过的参数在那里不存在，直接读得到 nil，界面显示空，
    /// 用户会以为这个参数没有值。回落到 schema 的 default 才是「不写就用它」的语义。
    public static func value(
        for key: String, in gameArgs: [String: JSONValue], schema: GameArgDef?
    ) -> JSONValue? {
        if let userValue = gameArgs[key] { return userValue }
        return schema?.defaultValue
    }

    /// 布尔参数的当前值（缺省当关）。
    /// 与 Settings 的「缺省当关」同一判据：显式 `false` 就是 `false`，
    /// 不能因为缺省当关就把用户的显式选择吞掉。引擎参数缺省一律当关，
    /// 因为它们大多是「开启某个额外行为」（全屏、vsync 等），默认开会让游戏行为与用户预期不符。
    /// 这是唯一的布尔取值实现：控件（`EngineArgRow`）与测试都走这里，
    /// 视图里不要再写一份「读 value、回落 default」的复制品。
    public static func booleanValue(
        for key: String, in gameArgs: [String: JSONValue], schema: GameArgDef?
    ) -> Bool {
        if let v = value(for: key, in: gameArgs, schema: schema)?.boolValue { return v }
        return false
    }

    /// 字符串列表参数的当前值（需要一个完整字典）。
    /// 拿到的是整个 `gameArgs` 而不是单个值：
    /// 传 `["x": value]` 这种伪造字典会因键名对不上而永远返回空。
    /// 控件手里只有当前参数的 Binding 时，
    /// 直接读 `value.arrayValue`（见 `EngineArgRow.arrayTextBinding`）。
    public static func arrayValue(
        for key: String, in gameArgs: [String: JSONValue], schema: GameArgDef?
    ) -> [String] {
        value(for: key, in: gameArgs, schema: schema)?.arrayValue?
            .compactMap { $0.stringValue } ?? []
    }

    /// 顺序判据是 `manifest.gameArgs` 的声明顺序（作者写的顺序有意义）。
    /// Swift 字典不保序，所以读 manifest 时保留 `Manifest.gameArgOrder`，
    /// 渲染走 `Manifest.orderedGameArgs`。
}
