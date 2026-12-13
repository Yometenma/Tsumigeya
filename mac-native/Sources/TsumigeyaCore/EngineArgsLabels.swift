// 引擎参数显示名与说明：优先本地表 → manifest 英文 label → key 本身（manifest 保持英文原值）。
import Foundation

public enum EngineArgsLabels {

    /// 取一个参数的中文显示名。
    ///
    /// - Parameters:
    ///   - engine: 引擎 folder
    ///   - key: 参数名
    ///   - manifestLabel: manifest 里的英文 `label`（可能为 nil）
    public static func label(
        engine: String, key: String, manifestLabel: String?
    ) -> String {
        // ① 我们的翻译表（表里存的是中文原文，按当前界面语言取译文；
        //    不能把取表写进 `table` 的值里——那是 static let，只会在首次访问时算一次，
        //    用户切换界面语言后就停在旧语言上了。）
        if let translated = table[engine]?[key] { return L10n.string(translated) }

        // ② manifest 的英文 label（兜底）
        if let manifestLabel, !manifestLabel.trimmingCharacters(in: .whitespaces).isEmpty {
            return manifestLabel
        }

        // ③ 键名本身（最后兜底 —— 绝不能显示空白）
        return key
    }

    /// 取一个参数的白话说明，帮普通玩家理解什么场景下需要修改它。
    public static func hint(engine: String, key: String) -> String? {
        if let text = hints[engine]?[key] ?? sharedHints[key] {
            return L10n.string(text)
        }
        return nil
    }

    /// 区分「常用设置」与「高级与兼容选项」：高频直觉选项（全屏、分辨率、编码、版本切换等）放首屏，
    /// 底层渲染/路径/脚本类参数默认折叠，避免把普通玩家吓退。
    public static func isAdvanced(engine: String, key: String) -> Bool {
        if key == "fullscreen" { return false }
        guard let basics = basicKeyOrder[engine] else { return false }
        return !basics.contains(key)
    }

    /// 常用设置的推荐展示顺序（避免旧版磁盘 manifest 字典无序导致「窗口高度」排在「窗口宽度」前面）。
    public static func basicSortOrder(engine: String, key: String) -> Int {
        if let order = basicKeyOrder[engine], let idx = order.firstIndex(of: key) {
            return idx
        }
        return key == "fullscreen" ? -1 : Int.max
    }

    private static let basicKeyOrder: [String: [String]] = [
        "nwjs": ["fullscreen", "version"],
        "tyrano": ["fullscreen", "version"],
        "mkxpz": ["fullscreen", "mouseControl", "mouseMapMove", "vsync", "defScreenW", "defScreenH"],
        "easyrpg": ["fullscreen", "testPlay", "scaling", "vsync", "showFps"],
        "nscripter": ["fullscreen", "encoding"],
        "wine": ["wineBackend", "locale", "graphicsBackend", "retinaMode", "virtualDesktop", "windowsVersion", "bepInExCompat", "executable"],
        "renpy": [],
    ]

    private static let sharedHints: [String: String] = [
        "fullscreen": "启动游戏时直接进入全屏画面。",
    ]

    private static let hints: [String: [String: String]] = [
        "nwjs": [
            "version": "如果游戏黑屏、闪退或画面异常，可尝试切换其他版本。",
        ],
        "tyrano": [
            "version": "如果游戏黑屏、闪退或画面异常，可尝试切换其他版本。",
        ],
        "mkxpz": [
            "mouseControl": "为原本仅支持键盘的 RPG Maker XP/VX/VX Ace 游戏启用鼠标点选菜单、推进对话与右键取消。",
            "mouseMapMove": "开启鼠标操作时，在地图界面左键点击可自动寻路移动；如与魔改移动脚本冲突可单独关闭。",
            "vsync": "开启可减少画面撕裂；如果感觉操作有延迟可关闭。",
            "defScreenW": "填 0 表示使用游戏默认窗口宽度。",
            "defScreenH": "填 0 表示使用游戏默认窗口高度。",
            "rgssVersion": "一般保持「自动」即可，仅在识别错误或闪退时手动指定。",
            "preferMetalRenderer": "Apple 芯片强烈建议开启，关闭后改用 OpenGL 容易掉帧。",
            "syncToRefreshrate": "在 120Hz 等高刷屏上开启可能导致游戏倍速，建议保持关闭。",
            "frameSkip": "画面卡顿时自动跳过部分帧以维持正常游戏速度。",
            "windowTitle": "留空则显示游戏默认标题。",
            "RTP": "提示缺少公共素材时，可在此填写额外的 RTP 素材目录。",
            "fontSub": "字体缺失或显示异常时用于替换字体，格式为「原字体>新字体」。",
            "preloadScript": "用于兼容 Windows 脚本接口的内置脚本，通常无需修改。",
            "midiSoundFont": "播放旧版 MIDI 背景音乐所使用的音源文件（.sf2）。",
        ],
        "easyrpg": [
            "testPlay": "开启 EasyRPG 内置调试模式：游戏内按 F9 可随时修改开关与变量，按住 Ctrl 可穿墙移动。",
            "scaling": "调整画面放大时的锐利或平滑效果。",
            "vsync": "开启可减少画面撕裂。",
            "showFps": "在画面角落显示实时帧率，排查卡顿时可开启。",
            "encoding": "对话文字显示乱码时手动指定文本编码。",
            "language": "多语言版本游戏可指定界面语言。",
            "rtpPath": "额外指定 RPG Maker 2000/2003 公共素材（RTP）目录。",
            "soundfontPath": "自定义播放 MIDI 背景音乐的音源文件。",
        ],
        "nscripter": [
            "encoding": "对话乱码时切换：日文原版选 Shift_JIS，汉化版通常选 GBK。",
        ],
        "wine": [
            "wineBackend": "默认跟随全局设置（内置 WineCX + DXMT）；不同后端使用独立 Windows 容器，互不干扰。",
            "locale": "默认使用日文环境以兼容大多数日文原版作品；简体中文汉化版若乱码可改选「简体中文」。",
            "graphicsBackend": "默认优先使用 DXMT（Metal 硬件加速）；老旧 2D 游戏若出现黑屏或花屏可切回 WineD3D。",
            "retinaMode": "开启后以 Retina 原生分辨率渲染画面，解决 MacBook 糊屏或窗口过小问题；如游戏界面变得过小可关闭。",
            "virtualDesktop": "将游戏限制在固定分辨率的虚拟桌面窗口中，解决老同人游戏全屏切屏卡死或分辨率错乱。",
            "windowsVersion": "默认为 Windows 10；老旧 2D 作品或早期引擎无法启动时可尝试切回 Windows 7 或 Windows XP。",
            "bepInExCompat": "自动合并注入 winhttp=n,b，让基于 BepInEx / XUnity.AutoTranslator 的 Unity 汉化或 Mod 开箱即用。",
            "syncMode": "msync 利用 macOS 原生信号量，性能最好；少数游戏卡死时可尝试切为 esync 或关闭。",
            "forceD3D11": "自动模式会在检测到 Unity D3D12 时追加 -force-d3d11，避免 Unity 6 在 DXMT 下崩溃。",
            "dllOverrides": "自定义 Wine DLL 加载优先级（如 d3d9=n,b 或 version=n,b），会自动与内置项合并。",
            "customEnvironment": "启动时附加给 Wine 的环境变量，每行一项 KEY=VALUE（如 DXMT_HUD=1）。",
            "debugLog": "开启后在最近启动日志中记录更详细的 Wine 警告信息，便于排查闪退问题。",
            "executable": "游戏的主启动程序（.exe），通常已自动识别。",
            "arguments": "启动时附加给游戏程序的命令行参数，一般留空即可。",
        ],
        "renpy": [
            "savedir": "自定义存档保存路径，留空或保持默认即可。",
            "command": "额外传递给 Ren'Py 的启动参数，一般留空即可。",
        ],
    ]

    /// 翻译表。
    /// 只翻 manifest 里会出现、或已装 manifest 里已经存在的参数：
    /// 已装 manifest 是用户磁盘上的数据，由当时的版本写入，
    /// 可能带着今天已不再生成的键（如 easyrpg 的 `encoding`），这些也要有中文，
    /// 否则用户看到的是一行英文标签。
    /// `integerScalingActive` / `fixedAspectRatio` 已从参数表单砍掉，
    /// 但翻译留着——旧数据里可能还有这些值，展示时不该显示英文。
    static let table: [String: [String: String]] = [
        "wine": [
            "wineBackend": "Wine 后端",
            "executable": "Windows 启动文件",
            "arguments": "启动参数（每行一项）",
            "locale": "Windows 语言环境",
            "graphicsBackend": "图形渲染后端",
            "retinaMode": "Retina 高分屏模式",
            "virtualDesktop": "虚拟桌面模式",
            "windowsVersion": "Windows 版本",
            "bepInExCompat": "BepInEx / XUnity 汉化兼容",
            "syncMode": "线程同步模式",
            "forceD3D11": "强制 Direct3D 11",
            "dllOverrides": "自定义 DLL 覆盖（每行一项）",
            "customEnvironment": "自定义环境变量（每行 KEY=VALUE）",
            "debugLog": "详细调试日志",
        ],
        "nwjs": [
            "version": "NW.js 版本",
            "fullscreen": "全屏启动",
        ],
        "mkxpz": [
            "rgssVersion": "RGSS 版本",
            "fullscreen": "全屏启动",
            "mouseControl": "鼠标操作",
            "mouseMapMove": "地图点击移动",
            "vsync": "垂直同步",
            "preferMetalRenderer": "Metal 渲染后端（关闭则用 OpenGL）",
            "syncToRefreshrate": "同步显示器刷新率",
            "frameSkip": "允许跳帧",
            "RTP": "额外 RTP / 归档目录",
            "windowTitle": "窗口标题",
            "fontSub": "字体替换（原名>新名）",
            "defScreenW": "窗口宽度（0 = 自动）",
            "defScreenH": "窗口高度（0 = 自动）",
            "preloadScript": "预载 Ruby 脚本",
            "midiSoundFont": "MIDI 音源（SF2）",
            // 已从表单砍掉，但旧数据里可能有——翻译留着
            "integerScalingActive": "整数缩放（像素最清晰）",
            "fixedAspectRatio": "固定宽高比",
        ],
        "easyrpg": [
            "encoding": "文本编码",
            "language": "语言",
            "rtpPath": "RTP 目录",
            "soundfontPath": "音源路径",
            "vsync": "垂直同步",
            "showFps": "显示帧率",
            "fullscreen": "全屏启动",
            "testPlay": "内置调试模式（F9）",
            "scaling": "缩放方式",
        ],
        "renpy": [
            "savedir": "存档目录",
            "command": "启动命令",
        ],
        // Tyrano 复用 NW.js 运行时，也有版本与全屏两项
        "tyrano": ["version": "NW.js 版本", "fullscreen": "全屏启动"],
        "kirikiri": ["fullscreen": "全屏启动"],
        // ONS 多一个 `encoding`：不选就会按探测结果走，选错就是乱码
        "nscripter": ["fullscreen": "全屏启动", "encoding": "脚本编码"],
        "siglus": ["fullscreen": "全屏启动"],
        "godot": ["fullscreen": "全屏启动"],
    ]
}
