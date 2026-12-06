// 引擎参数的固定枚举选项表（仅收录语义确定的枚举，manifest 未提供 options 时作为下拉数据源）。
import Foundation

public enum EngineArgsOptions {

    /// 一个选项。
    public struct Option: Sendable, Equatable {
        /// 写进 gameArgs 的值。
        public let value: String
        /// 界面上显示的文字。
        public let label: String

        public init(value: String, label: String) {
            self.value = value
            self.label = label
        }
    }

    /// 内置选项表：引擎 folder → 参数名 → 选项。
    /// `rgssVersion` 的语义由 `MkxpzConfig.resolveRtp` 决定：`intValue` 为 1/2/3 才当成用户指定，
    /// 其余（含 0、空、乱填）一律视为自动。
    /// 所以 `0` = 自动（让 mkxp-z 按归档魔数判断 RGSS 版本），
    /// `1/2/3` = 强制指定 XP / VX / VX Ace。
    /// manifest 的 `default` 是 `"0"`，所以「自动」必须是下拉的默认选中项；否则一进来就是「XP」，
    /// 用户不改就等于替所有游戏强制选了 XP（对 VX Ace 游戏是错的）。
    public static let builtin: [String: [String: [Option]]] = [
        "wine": [
            "wineBackend": [
                Option(value: "default", label: L10n.string("跟随全局设置")),
                Option(value: "managed", label: L10n.string("内置 Wine（WineCX + DXMT）")),
                Option(value: "crossover", label: L10n.string("本机 CrossOver")),
                Option(value: "custom", label: L10n.string("自定义外部 Wine")),
            ],
            "locale": [
                Option(value: "ja_JP.UTF-8", label: L10n.string("日文")),
                Option(value: "zh_CN.UTF-8", label: L10n.string("简体中文")),
                Option(value: "en_US.UTF-8", label: L10n.string("英文")),
            ],
            "graphicsBackend": [
                Option(value: "auto", label: L10n.string("自动（优先 DXMT）")),
                Option(value: "dxmt", label: "DXMT (Metal)"),
                Option(value: "wined3d", label: L10n.string("WineD3D（老游戏回退）")),
            ],
            "virtualDesktop": [
                Option(value: "off", label: L10n.string("关闭")),
                Option(value: "1280x720", label: "1280 × 720 (HD)"),
                Option(value: "1600x900", label: "1600 × 900"),
                Option(value: "1920x1080", label: "1920 × 1080 (Full HD)"),
                Option(value: "1024x768", label: "1024 × 768 (4:3)"),
                Option(value: "800x600", label: "800 × 600 (4:3)"),
            ],
            "windowsVersion": [
                Option(value: "win10", label: "Windows 10"),
                Option(value: "win7", label: "Windows 7"),
                Option(value: "winxp", label: "Windows XP"),
            ],
            "syncMode": [
                Option(value: "msync", label: L10n.string("msync（推荐）")),
                Option(value: "esync", label: "esync"),
                Option(value: "off", label: L10n.string("关闭")),
            ],
            "forceD3D11": [
                Option(value: "auto", label: L10n.string("自动（Unity D3D12 时启用）")),
                Option(value: "on", label: L10n.string("开启")),
                Option(value: "off", label: L10n.string("关闭")),
            ],
        ],
        "mkxpz": [
            "rgssVersion": [
                Option(value: "0", label: L10n.string("自动（按游戏文件判断）")),
                Option(value: "1", label: "RPG Maker XP（RGSS 1）"),
                Option(value: "2", label: "RPG Maker VX（RGSS 2）"),
                Option(value: "3", label: "RPG Maker VX Ace（RGSS 3）"),
            ],
        ],
        // 默认必须是「自动」：ONSyuri 自己的默认编码是 gbk，
        // 而 DLsite 上多数 ONS 作品是日文原版（SJIS）。不给 auto 就等于替所有游戏选了 GBK，
        // 日文作品全变乱码。
        "nscripter": [
            "encoding": [
                Option(value: "auto", label: L10n.string("自动（按脚本内容判断）")),
                Option(value: "sjis", label: L10n.string("Shift_JIS（日文原版）")),
                Option(value: "gbk", label: L10n.string("GBK（简体中文）")),
                Option(value: "utf8", label: "UTF-8"),
            ],
        ],
    ]

    /// 把 gameArgs 里的值统一转成「选项值字符串」。
    /// `gameArgs["rgssVersion"]` 的存储类型是 int（manifest 的 default 是 `"0"`，但实际存的是从
    /// ini 推断后写回的整数），而 `JSONValue.int(0).stringValue` 是 nil。
    /// 于是 Picker 的 `get` 拿到 nil，回落显示第一项；若 tag 是 `"0"` 而 get 返回 nil，
    /// Picker 匹配不上，界面会显示裸数字或空白。所以这里必须同时认 string 和 int。
    public static func normalizedValue(_ raw: JSONValue?) -> String? {
        guard let raw else { return nil }
        if let s = raw.stringValue { return s }
        if let n = raw.intValue { return String(n) }
        return nil
    }

    /// 查某个参数的内置选项。
    ///
    /// - Returns: 选项表；`nil` = 没有内置选项（调用方回落成文本框）
    public static func options(engine: String, key: String) -> [Option]? {
        builtin[engine]?[key]
    }

    /// 把一个已存的值转成下拉要显示的标签。
    /// 必须能处理「存了个不认识的数字」（用户手改过 `gameArgs`，或从旧版本带过来一个
    /// `rgssVersion: 5`）：不能显示空白（用户会以为没设置），要显示「未知值（N）」并让他能改掉。
    public static func label(
        forValue value: String?, options: [Option]
    ) -> String {
        guard let value, !value.isEmpty else {
            // 没有值 → 显示第一项（通常是「自动」）
            return options.first?.label ?? ""
        }
        if let match = options.first(where: { $0.value == value }) {
            return match.label
        }
        // 不认识的值 → 明确显示出来，不静默当成自动
        return String(format: L10n.string("未知值（%@）"), "\(value)")
    }

    /// 判断一个值是否被选项表认识。
    public static func isKnown(_ value: String?, options: [Option]) -> Bool {
        guard let value, !value.isEmpty else { return true }   // 空 = 用默认，算认识
        return options.contains { $0.value == value }
    }
}
