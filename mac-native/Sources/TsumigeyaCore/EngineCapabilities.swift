import Foundation

public struct EngineCapabilities: Sendable {
    public let launch: String
    public let translation: String
    public let cheats: String
    public static func forEngine(_ folder: String) -> Self {
        let canonical = WineRuntime.canonicalEngine(folder)
        let launch = canonical == "wine" ? L10n.string("通过 Wine 运行 Windows 程序，兼容性取决于作品及其依赖") : EngineRegistry.find(folder: folder)?.launchable == true ? L10n.string("已接入启动路径，兼容性以作品实测为准") : L10n.string("仅识别，未接入启动")
        let module = AssistanceModules.forRuntime(canonical)
        let cheats: String
        if let modCheats = module?.cheats {
            cheats = modCheats
        } else {
            switch canonical {
            case "wine":
                cheats = L10n.string("Windows 进程内存数值扫描、筛选与锁定")
            case "easyrpg":
                cheats = L10n.string(".lsd 存档修改器（金钱/物品/角色/变量/开关）与内置 F9 调试模式")
            case "nscripter":
                cheats = L10n.string("存档变量修改器（全局/局部数字与文本变量）")
            default:
                cheats = L10n.string("未接入")
            }
        }
        return .init(launch: launch, translation: module?.translation ?? L10n.string("未接入"), cheats: cheats)
    }
}
