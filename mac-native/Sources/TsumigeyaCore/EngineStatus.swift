// 引擎页的数据层：每个引擎的运行时状态。
// 「已装」的判据是 `BinaryPaths.binary(for:)` 能返回真实存在的路径，
// 而不是 `modules/<引擎>/` 目录存在——下载中断会留下半截目录（目录建了、二进制没解出来），
// 只看目录会误报已装，点启动才发现跑不了。
import Foundation

public enum EngineStatus {

    /// 一个引擎在页面上的状态。
    public struct Entry: Sendable, Identifiable {
        public var id: String { definition.folder }
        public let definition: EngineDefinition

        /// 运行时是否可用（`BinaryPaths` 能给出一条真实存在的路径，不是「目录存在」）。
        public let installed: Bool
        /// 二进制路径（`installed == false` 时为 nil）。
        public let binaryPath: String?
        /// 需要在页面上显示的警告。
        public let warning: Warning?

        public init(
            definition: EngineDefinition, installed: Bool,
            binaryPath: String?, warning: Warning?
        ) {
            self.definition = definition
            self.installed = installed
            self.binaryPath = binaryPath
            self.warning = warning
        }
    }

    /// 两种警告语义不同，不能合并成一个「警告」：
    /// `unverified` 是我们自己的问题（这个引擎还没在任何真实游戏上验证过启动）；
    /// `upstreamGate` 是上游的问题（运行时作者声明不支持跑商业游戏）。
    /// 写成同一句「可能有问题」会让用户分不清「要不要试」还是「根本别指望」。
    public enum Warning: Sendable, Equatable {
        /// 引擎还没在任何真实游戏上验证过启动，运行时路径也没实测。
        case unverified
        /// 运行时已实测，但启动参数没在真实游戏上验过。
        /// 与 `unverified` 分开有意义：Tyrano 复用 NW.js，那个运行时跑过真实游戏，
        /// 所以「运行时路径已实测」成立，缺的是「游戏怎么被拉起来」这一步；
        /// 两者责任归属不同（前者是安装，后者是启动）。
        case unverifiedLaunchOnly
        /// 上游明确声明不支持（如实转达，不替用户挡）。
        case upstreamGate(reason: String)
    }

    /// 扫描所有引擎的状态。
    ///
    /// - Parameter dataDir: 数据目录
    public static func scan(
        dataDir: String,
        fileManager: FileManager = .default,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        listDir: (String) -> [String] = { dir in
            (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        }
    ) -> [Entry] {
        EngineRegistry.all.map { definition in

            // Tyrano 没有自己的运行时，复用 NW.js。
            // 若照常调 `BinaryPaths.binary(for: "tyrano")`，
            // 它会返回 nwjs 的路径、让 `installed` 变成 true，界面就显示「已装」。这是假阳性：
            // 用户会以为 Tyrano 有自己的运行时而去点「重装」，装上的其实是早就有的 NW.js。
            // 这里改为查 NW.js 是否已装，并把「复用」这件事表达给 UI。
            let effectiveFolder: String
            if definition.folder == "tyrano" {
                effectiveFolder = "nwjs"
            } else {
                effectiveFolder = definition.folder
            }

            var version = ""
            if effectiveFolder == "nwjs" {
                version = NwjsVersion.resolve(
                    dataDir: dataDir, current: nil, fileManager: fileManager) ?? ""
            }

            let binary = BinaryPaths.binary(
                for: effectiveFolder, dataDir: dataDir,
                version: version, arch: Arch.current().rawValue,
                fileExists: fileExists, listDir: listDir)

            return Entry(
                definition: definition,
                installed: binary != nil,
                binaryPath: binary,
                warning: warningFor(definition)
            )
        }
    }

    /// 这个引擎是否复用别的引擎的运行时（不需要单独安装）。
    /// 只有 Tyrano：HTML5 游戏只需要浏览器内核，NW.js 就是那个内核。
    public static func reusesRuntime(of definition: EngineDefinition) -> String? {
        definition.folder == "tyrano" ? "nwjs" : nil
    }

    /// 这个引擎该显示什么警告。
    /// 判据是引擎定义里的显式标记，不是名字里带什么：`launchable == false` 是只识别引擎，
    /// 其余由上游声明决定。
    private static func warningFor(_ definition: EngineDefinition) -> Warning? {
        // 吉里吉里：上游 krkrsdl2 官方页声明不支持用本运行时跑未修改的商业游戏。
        // 这里如实转达，不替用户挡——它并不会真的拦住，
        // 所以文案要说清这是上游立场而不是我们的限制。
        if definition.folder == "kirikiri" {
            return .upstreamGate(
                reason: L10n.string("krkrsdl2 作者声明：不支持用本运行时跑未修改的商业游戏（建议用 Wine / GameNative）。")
                    + L10n.string("这只是上游立场，实际通常能跑。"))
        }

        // 这几个引擎还没有任何真实游戏样本验证过启动：路径来自真实下载包的结构，
        // 启动参数沿用通用约定。
        // Tyrano 不适用：它复用 NW.js，运行时安装路径已实测，缺的只是启动参数验证。
        if definition.folder == "tyrano" {
            return .unverifiedLaunchOnly
        }
        // nscripter 不在这个清单里：
        // 已在 macOS 上用真实作品（`nscript.dat` + `arc.nsa`）跑通标题画面与菜单，
        // `-r` / `--enc` / 字体 / ASCII 别名等启动参数已实测。
        // 未覆盖的是 `nt2` / `nt3` 加密包与 Lua 作品，属于作品差异，不构成引擎级警告。
        if ["siglus", "godot"].contains(definition.folder) {
            return .unverified
        }

        return nil
    }

    /// 已装数量（引擎页标题用）。
    public static func installedCount(_ entries: [Entry]) -> Int {
        entries.filter(\.installed).count
    }
}
