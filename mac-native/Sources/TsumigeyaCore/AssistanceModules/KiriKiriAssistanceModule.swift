import Foundation

struct KiriKiriAssistanceModule: AssistanceEngineModule {
    let info = AssistanceModuleInfo(
        id: .kirikiri,
        runtime: "kirikiri",
        title: "KiriKiri / KAG",
        transport: .fileBridge,
        translation: nil,
        cheats: L10n.string("f / sf 变量搜索、编辑与锁定"),
        installationNote: L10n.string("应用前需退出游戏；会在游戏目录添加独立的 afterinit.tjs 与 .tsumigeya-assist，不修改 data.xp3。若作品已有自定义 afterinit.tjs 或加密拦截外部脚本，将安全中止。"),
        cheatInstructions: L10n.string("启用后启动游戏并进入可操作画面，在这里实时搜索、修改或锁定游戏变量（f.*）与系统变量（sf.*）。")
    )
    let scripts = [AssistanceScript(filename: "kirikiri.tjs", resource: "kirikiri.tjs")]
    let entrySource: String? = """
    try {
        var _tsmgBase = Storages.extractStoragePath(Storages.getPlacedPath("afterinit.tjs"));
        if (_tsmgBase === void || _tsmgBase == "") _tsmgBase = System.exePath;
        var _tsmgScript = _tsmgBase + ".tsumigeya-assist/kirikiri.tjs";
        if (Storages.isExistentStorage(_tsmgScript)) {
            global._tsumigeyaBaseDir = _tsmgBase;
            Scripts.execStorage(_tsmgScript);
        }
    } catch (e) {
        Debug.message("[Tsumigeya] afterinit failed: " + e.message);
    }

    """

    func matchesProcess(_ command: String, project: AssistanceProject) -> Bool {
        let lower = command.lowercased()
        return command.contains(project.root.path) && (lower.contains("krkr") || lower.contains("kirikiri"))
    }

    func detect(_ root: URL) throws -> AssistanceProject? {
        let fm = FileManager.default
        let xp3 = root.appendingPathComponent("data.xp3")
        let initTjs = root.appendingPathComponent("data/system/Initialize.tjs")
        let identityFile: URL
        if fm.fileExists(atPath: xp3.path) {
            identityFile = xp3
        } else if fm.fileExists(atPath: initTjs.path) {
            identityFile = initTjs
        } else {
            return nil
        }
        let digest = try NativeAssistance.hash(identityFile, within: root)
        let identity = SHA256.hex(Array((root.path + "\0KiriKiri\0" + identityFile.lastPathComponent + "\0" + digest).utf8))
        return AssistanceProject(
            root: root,
            page: root.appendingPathComponent("afterinit.tjs"),
            content: root,
            edition: "KiriKiri",
            identity: identity,
            engine: .kirikiri
        )
    }

    func extract(_ project: AssistanceProject) throws -> [TranslationEntry] {
        throw AssistanceError.invalid(L10n.string("当前引擎模块尚未接入翻译。"))
    }
}
