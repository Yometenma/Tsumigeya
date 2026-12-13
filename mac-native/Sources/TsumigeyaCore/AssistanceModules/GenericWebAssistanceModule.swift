import Foundation

struct GenericWebAssistanceModule: AssistanceEngineModule {
    let info = AssistanceModuleInfo(
        id: .webGeneric,
        runtime: "web",
        title: "Web / HTML5",
        transport: .webPanel,
        translation: nil,
        cheats: L10n.string("游戏变速、全局数值搜索、对象浏览与本地存储编辑"),
        installationNote: L10n.string("应用前需退出游戏；会备份原始 HTML 页面并仅添加辅助加载入口，不改动游戏脚本。适用于非 MV/MZ、非 Tyrano 的 NW.js 与 HTML5 作品。"),
        cheatInstructions: L10n.string("启用后启动游戏，点击右上角「游戏辅助」或按 ⇧F8 呼出面板。\n• 游戏变速：0.5x–5x 时间缩放，一键恢复原速\n• 数值查找：扫描全局对象数值，支持精确值、未知初值及增减筛选与锁定\n• 对象浏览：按路径查看与修改全局标量属性\n• 本地存储：浏览、编辑或导出 localStorage 存档键值")
    )
    let scripts = [
        AssistanceScript(filename: "loader.js", resource: "loader.js"),
        AssistanceScript(filename: "cheats.js", resource: "web-cheats.js"),
        AssistanceScript(filename: "panel.js", resource: "web-panel.js"),
    ]

    func detect(_ root: URL) throws -> AssistanceProject? {
        let entry: WebAssistanceEntry
        if let pkgEntry = try? WebAssistanceEntry.load(root) {
            entry = pkgEntry
        } else {
            let fm = FileManager.default
            let candidates = [
                root.appendingPathComponent("www/index.html"),
                root.appendingPathComponent("index.html"),
                root.appendingPathComponent("resources/app/index.html"),
            ]
            guard let page = candidates.first(where: {
                fm.fileExists(atPath: $0.path) && $0.resolvingSymlinksInPath().path.hasPrefix(root.path + "/")
            }) else {
                return nil
            }
            entry = WebAssistanceEntry(page: page.standardizedFileURL.resolvingSymlinksInPath(),
                                       content: page.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath())
        }

        let digest = try NativeAssistance.hash(entry.page, within: root)
        let identity = SHA256.hex(Array((root.path + "\0" + entry.page.path + "\0" + digest + "\0WebGeneric").utf8))
        return AssistanceProject(
            root: root,
            page: entry.page,
            content: entry.content,
            edition: "HTML5",
            identity: identity,
            engine: .webGeneric
        )
    }

    func extract(_ project: AssistanceProject) throws -> [TranslationEntry] {
        throw AssistanceError.invalid(L10n.string("当前引擎模块尚未接入翻译。"))
    }
}
