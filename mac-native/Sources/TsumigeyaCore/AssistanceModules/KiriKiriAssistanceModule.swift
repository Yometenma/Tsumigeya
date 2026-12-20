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
        var catalog = TranslationCatalog(identity: project.identity)
        let fm = FileManager.default

        // 1. 散装 .ks 剧本
        if let enumerator = fm.enumerator(
            at: project.root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let url as URL in enumerator {
                let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                if vals?.isSymbolicLink == true { enumerator.skipDescendants(); continue }
                guard vals?.isRegularFile == true,
                      url.pathExtension.lowercased() == "ks",
                      (vals?.fileSize ?? 0) <= 8 * 1024 * 1024,
                      let raw = try? Data(contentsOf: url),
                      let text = Self.decodeKAGScript(raw) else { continue }
                let lines = TyranoAssistanceModule.parse(text)
                catalog.merge(lines.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 4096 }
                    .map { .init(source: $0, contexts: [url.lastPathComponent]) })
            }
        }

        // 2. .xp3 归档内未加密 .ks 剧本
        let topItems = (try? fm.contentsOfDirectory(at: project.root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        for xp3URL in topItems where xp3URL.pathExtension.lowercased() == "xp3" {
            guard let archiveData = try? Data(contentsOf: xp3URL, options: .mappedIfSafe),
                  let archive = try? XP3Archive.inspect(archiveData) else { continue }
            for entry in archive.entries where !entry.isEncrypted && entry.path.lowercased().hasSuffix(".ks") {
                guard let raw = try? archive.readEntry(entry, from: archiveData),
                      let text = Self.decodeKAGScript(raw) else { continue }
                let lines = TyranoAssistanceModule.parse(text)
                let ctx = "\(xp3URL.lastPathComponent):\(entry.path)"
                catalog.merge(lines.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 4096 }
                    .map { .init(source: $0, contexts: [ctx]) })
            }
        }

        guard !catalog.entries.isEmpty else {
            throw AssistanceError.invalid(L10n.string("未在目录或未加密 XP3 归档中找到可提取的 KAG (.ks) 台词。"))
        }
        return catalog.entries
    }

    private static func decodeKAGScript(_ data: Data) -> String? {
        if data.count >= 2, data[0] == 0xFF, data[1] == 0xFE {
            return String(data: data.dropFirst(2), encoding: .utf16LittleEndian)
        }
        if data.count >= 3, data[0] == 0xEF, data[1] == 0xBB, data[2] == 0xBF {
            return String(data: data.dropFirst(3), encoding: .utf8)
        }
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        if let sjis = String(data: data, encoding: .shiftJIS) { return sjis }
        return String(data: data, encoding: .utf16LittleEndian)
    }
}
