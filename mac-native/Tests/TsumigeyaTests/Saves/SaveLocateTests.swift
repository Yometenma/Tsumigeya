// 存档定位、列举及旧格式兼容。
import Foundation
import Testing

@testable import TsumigeyaCore

// MARK: - nwjs

@Suite("nwjs 存档位置")
struct NwjsSaveLocateTests {

    /// `main = www/index.html` 时，即使根目录有残留的 `.rpgsave`，也必须指向 `www/save`。
    ///
    /// 作者打包时塞进 `save/` 的旧档会让人误判「存档在根 save/」；后果是用户真的存了档（写到 `www/save`）之后，
    /// 界面仍显示别人的旧档，他自己的一条都看不到。
    @Test("main 在 www 时指向 www/save，不看根目录残留")
    func mainInWwwIgnoresRootSaves() {
        let loc = SaveLocate.detect(
            engine: "nwjs",
            wwwSave: DirSnapshot(path: "/games/苍蓝星/www/save", entries: []),   // 空（用户没存过档）
            gameSave: DirSnapshot(
                path: "/games/苍蓝星/save",
                entries: ["file1.rpgsave", "file2.rpgsave", "file3.rpgsave"]),   // ← 残留档！
            packageMain: "www/index.html"
        )
        #expect(loc?.dir == "/games/苍蓝星/www/save",
                "main 在 www 时必须指向 www/save，哪怕根 save/ 里有旧档")
    }

    /// `main` 就在根（`index.html`）→ 存档在根 `save/`。
    @Test("main 在根时指向根 save")
    func mainAtRoot() {
        let loc = SaveLocate.detect(
            engine: "nwjs",
            gameSave: DirSnapshot(path: "/games/MyGame/save", entries: ["file1.rpgsave"]),
            packageMain: "index.html"
        )
        #expect(loc?.dir == "/games/MyGame/save")
    }

    /// `./www/` 前缀也要认（有些 package.json 这么写）。
    @Test("./www 前缀也算 www")
    func dotSlashWww() {
        let loc = SaveLocate.detect(
            engine: "nwjs",
            wwwSave: DirSnapshot(path: "/games/X/www/save", entries: []),
            packageMain: "./www/index.html"
        )
        #expect(loc?.dir == "/games/X/www/save")
    }

    /// 即使 `www/save` 还没创建（entries 为空），也要指向它：那是用户还没存过档，与「不知道在哪」是两件事。
    @Test("www/save 不存在也指向它")
    func pointsToMissingWwwSave() {
        // ① 目录成立（但空）
        let loc1 = SaveLocate.detect(
            engine: "nwjs",
            wwwSave: DirSnapshot(path: "/games/苍蓝星/www/save", entries: []),
            packageMain: "www/index.html"
        )
        #expect(loc1?.dir == "/games/苍蓝星/www/save")

        // ② 目录根本不存在 → 用 gameRoot 拼出完整路径。
        // 返回字面量 `"www/save"`（相对路径）对 UI 没用：「在访达中显示」会指向未知位置。
        let loc2 = SaveLocate.detect(
            engine: "nwjs",
            wwwSave: nil,
            gameSave: nil,
            packageMain: "www/index.html",
            gameRoot: "/games/苍蓝星"
        )
        #expect(loc2 != nil, "读得到 main 就必须给出位置（哪怕是空的）")
        #expect(loc2?.dir == "/games/苍蓝星/www/save", "必须是绝对路径")
        #expect(loc2?.dir.hasPrefix("/") == true, "以 / 开头")
    }

    /// 读不到 `main` 才退回启发式（哪个目录存在就用哪个）。
    @Test("读不到 main 时退回启发式")
    func fallsBackWithoutMain() {
        let loc = SaveLocate.detect(
            engine: "nwjs",
            gameSave: DirSnapshot(path: "/games/Y/save", entries: ["file1.rpgsave"]),
            packageMain: nil
        )
        #expect(loc?.dir == "/games/Y/save")
    }

    /// 什么都没有返回 nil（不知道在哪）。
    @Test("什么线索都没有时返回 nil")
    func noCluesReturnsNil() {
        let loc = SaveLocate.detect(engine: "nwjs", packageMain: nil)
        #expect(loc == nil)
    }
}

// MARK: - mkxpz

@Suite("mkxpz 存档位置")
struct MkxpzSaveLocateTests {

    /// 约定 ①：`Data/` 里有存档文件 → 用 Data。
    @Test("Data 里有存档")
    func dataHasSaves() {
        let loc = SaveLocate.detect(
            engine: "mkxpz",
            dataDir: DirSnapshot(path: "/games/Ace/Data",
                                 entries: ["Save1.rvdata2", "Scripts.rvdata2"])
        )
        #expect(loc?.dir == "/games/Ace/Data")
    }

    /// 约定 ②：根目录有存档文件 → 用根。
    @Test("根目录有存档")
    func rootHasSaves() {
        let loc = SaveLocate.detect(
            engine: "mkxpz",
            root: DirSnapshot(path: "/games/Ace",
                              entries: ["Save1.rvdata2", "Game.exe"])
        )
        #expect(loc?.dir == "/games/Ace")
    }

    /// 约定 ③：`Save/` 子目录存在就用（哪怕空）。
    @Test("Save 子目录存在就用")
    func saveSubdir() {
        let loc = SaveLocate.detect(
            engine: "mkxpz",
            saveDir: DirSnapshot(path: "/games/Ace/Save", entries: []),
            root: DirSnapshot(path: "/games/Ace", entries: ["Game.exe"])
        )
        #expect(loc?.dir == "/games/Ace/Save")
    }

    /// 优先级：Data > 根 > Save 子目录。
    @Test("优先级 Data > 根 > Save")
    func priority() {
        let loc = SaveLocate.detect(
            engine: "mkxpz",
            dataDir: DirSnapshot(path: "/games/X/Data", entries: ["Save1.rvdata2"]),
            saveDir: DirSnapshot(path: "/games/X/Save", entries: []),
            root: DirSnapshot(path: "/games/X", entries: ["Save2.rvdata2"])
        )
        #expect(loc?.dir == "/games/X/Data", "Data 优先")
    }

    /// VX / XP 的扩展名也要认，不只是 rvdata2。
    @Test("三种 RGSS 扩展名都认")
    func allRgssExtensions() {
        for ext in ["rvdata2", "rvdata", "rxdata"] {
            let loc = SaveLocate.detect(
                engine: "mkxpz",
                dataDir: DirSnapshot(path: "/games/X/Data", entries: ["Save1.\(ext)"])
            )
            #expect(loc?.dir == "/games/X/Data", "\(ext) 该被认出来")
        }
    }
}

// MARK: - 不猜的引擎

@Suite("不猜位置的引擎")
struct UnknownSaveLocateTests {

    /// Tyrano / 吉里吉里故意返回 nil：它们的存档位置还没实测，猜错的代价比「不知道」大得多
    /// （猜错会让用户看到别人的档，以为自己的丢了）。
    @Test("Tyrano 与吉里吉里返回 nil")
    func unknownEngines() {
        #expect(SaveLocate.detect(engine: "tyrano") == nil)
        #expect(SaveLocate.detect(engine: "kirikiri") == nil)
    }

    /// 陌生引擎也返回 nil（不猜）。
    @Test("陌生引擎返回 nil")
    func unknownEngine() {
        #expect(SaveLocate.detect(engine: "no-such") == nil)
    }
}

// MARK: - 条目分类

@Suite("存档条目分类")
struct SaveEntriesTests {

    /// 点开头的系统噪音一律跳过。
    /// `._file1.rpgsave` 是 macOS 的 AppleDouble（163 字节元数据镜像），会命中「任意 .rpgsave」的槽判据，
    /// 在列表里多出一个幽灵存档。
    @Test("点开头文件被跳过")
    func skipsDotFiles() {
        let result = SaveEntries.classify(
            entries: ["file1.rpgsave", "._file1.rpgsave", ".DS_Store", "file2.rpgsave"],
            engine: "nwjs"
        )
        #expect(result.slots == ["file1.rpgsave", "file2.rpgsave"])
        #expect(!result.slots.contains("._file1.rpgsave"))
    }

    /// 先判 config 再判 slot：顺序反了 `config.rpgsave` 会被匹配成槽（用户以为它是第 0 号档）。
    @Test("config 不会被当成槽")
    func configNotSlot() {
        let result = SaveEntries.classify(
            entries: ["file1.rpgsave", "config.rpgsave", "global.rpgsave"],
            engine: "nwjs"
        )
        #expect(result.slots == ["file1.rpgsave"])
        #expect(result.configs.sorted() == ["config.rpgsave", "global.rpgsave"])
    }

    /// 自然排序：`file10` 必须在 `file2` 后面。字符串排序会让用户的槽顺序乱掉。
    @Test("按数字自然排序")
    func naturalOrdering() {
        let result = SaveEntries.classify(
            entries: ["file10.rpgsave", "file2.rpgsave", "file1.rpgsave"],
            engine: "nwjs"
        )
        #expect(result.slots == ["file1.rpgsave", "file2.rpgsave", "file10.rpgsave"])
    }

    /// 不相关文件被忽略（不是存档数据）。
    @Test("无关文件被忽略")
    func ignoresIrrelevant() {
        let result = SaveEntries.classify(
            entries: ["file1.rpgsave", "readme.txt", "debug.log"],
            engine: "nwjs"
        )
        #expect(result.slots == ["file1.rpgsave"])
        #expect(result.configs.isEmpty)
    }
}

// MARK: - 自然排序（单独测）

@Suite("自然排序")
struct NaturalCompareTests {

    @Test("数字按大小")
    func numeric() {
        #expect(SaveEntries.naturalCompare("file2", "file10"))
        #expect(!SaveEntries.naturalCompare("file10", "file2"))
    }

    @Test("相同则按长度")
    func shorterFirst() {
        #expect(SaveEntries.naturalCompare("a", "aa"))
    }

    @Test("文本按字典序")
    func text() {
        #expect(SaveEntries.naturalCompare("abc", "abd"))
    }
}
// MARK: - 手动指定目录

@Suite("手动指定存档目录")
struct SaveDirectoryOverrideTests {

    @Test("有效的空目录保持 empty 而不是 unknown")
    func emptyDirectoryIsKnown() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("tsmg-save-override-\(UUID().uuidString)")
        let directory = root.appendingPathComponent("自定义存档")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let listing = SaveStore.list(
            gamePath: root.appendingPathComponent("Game.exe").path,
            engine: "tyrano",
            overrideDirectory: directory.path)

        #expect(listing.dir == directory.path)
        #expect(listing.items.isEmpty)
    }

    @Test("手动目录中的存档可列出")
    func listsFilesFromOverride() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("tsmg-save-override-\(UUID().uuidString)")
        let directory = root.appendingPathComponent("save")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: directory.appendingPathComponent("file1.sav"))
        defer { try? fm.removeItem(at: root) }

        let listing = SaveStore.list(
            gamePath: root.appendingPathComponent("Game.exe").path,
            engine: "tyrano",
            overrideDirectory: directory.path)

        #expect(listing.dir == directory.path)
        #expect(listing.items.map(\.name) == ["file1.sav"])
    }

    @Test("失效手动目录仍是 unknown")
    func missingOverrideIsUnknown() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-save-override-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let listing = SaveStore.list(
            gamePath: root.appendingPathComponent("Game.exe").path,
            engine: "kirikiri",
            overrideDirectory: root.appendingPathComponent("不存在").path)

        #expect(listing.dir == nil)
        #expect(listing.items.isEmpty)
    }
}

@Suite("存档展示名称")
struct SaveDisplayFormatterTests {

    @Test("常见引擎存档文件转为玩家可读名称并提取槽位编号")
    func formatsKnownSaveNames() {
        let slot1 = SaveItem(name: "file1.rpgsave", size: 1024, modified: nil, isConfig: false)
        #expect(slot1.displayTitle == "存档 1")
        #expect(slot1.slotNumber == 1)

        let autoSave = SaveItem(name: "file0.rpgsave", size: 512, modified: nil, isConfig: false)
        #expect(autoSave.displayTitle == "自动存档")
        #expect(autoSave.slotNumber == nil)

        let rgssSlot = SaveItem(name: "Save03.rvdata2", size: 2048, modified: nil, isConfig: false)
        #expect(rgssSlot.displayTitle == "存档 3")
        #expect(rgssSlot.slotNumber == 3)

        let globalFile = SaveItem(name: "global.rpgsave", size: 256, modified: nil, isConfig: true)
        #expect(globalFile.displayTitle == "全局进度与画廊")

        let configFile = SaveItem(name: "config.rpgsave", size: 128, modified: nil, isConfig: true)
        #expect(configFile.displayTitle == "游戏系统设置")

        let unknown = SaveItem(name: "custom_progress.sav", size: 512, modified: nil, isConfig: false)
        #expect(unknown.displayTitle == "custom_progress.sav")
        #expect(unknown.slotNumber == nil)
    }
}

// MARK: - Wine 存档探测与安全备份

@Suite("Wine 存档定位与安全导入导出")
struct WineSaveLocateTests {

    @Test("游戏目录内常见存档文件夹优先，且不误判普通 Data 资源目录")
    func gameFolderPriorityAndDataGuard() {
        let saveLoc = SaveLocate.detect(
            engine: "wine",
            wineCandidates: [
                WineSaveCandidate(path: "/games/A/Save", relativeName: "Save", entries: ["slot1.sav"], source: .gameSubdir),
                WineSaveCandidate(path: "/prefix/drive_c/users/u/AppData/LocalLow/Co/A", relativeName: "Co/A", entries: ["s.dat"], source: .prefixLocalLow),
            ],
            wineMatchHints: ["A"]
        )
        #expect(saveLoc?.dir == "/games/A/Save")

        // Data 目录只有资源文件（无存档特征）时不应误判
        let assetOnlyData = SaveLocate.detect(
            engine: "wine",
            wineCandidates: [
                WineSaveCandidate(path: "/games/B/Data", relativeName: "Data", entries: ["resources.assets", "sharedassets0.assets"], source: .gameDataDir),
            ],
            wineMatchHints: ["B"]
        )
        #expect(assetOnlyData == nil)

        // Data 目录存在明确存档文件时应命中
        let saveInData = SaveLocate.detect(
            engine: "wine",
            wineCandidates: [
                WineSaveCandidate(path: "/games/B/Data", relativeName: "Data", entries: ["Save01.sav", "resources.assets"], source: .gameDataDir),
            ],
            wineMatchHints: ["B"]
        )
        #expect(saveInData?.dir == "/games/B/Data")
    }

    @Test("容器内 LocalLow 精准匹配游戏名，多候选无法唯一确定时返回 nil")
    func prefixLocalLowMatchingAndAmbiguity() {
        let matched = SaveLocate.detect(
            engine: "wine",
            wineCandidates: [
                WineSaveCandidate(path: "/prefix/drive_c/users/u/AppData/LocalLow/StudioA/OtherGame", relativeName: "StudioA/OtherGame", entries: ["s1.dat"], source: .prefixLocalLow),
                WineSaveCandidate(path: "/prefix/drive_c/users/u/AppData/LocalLow/StudioB/ChronicleRPG", relativeName: "StudioB/ChronicleRPG", entries: ["save1.es3", "Player.log"], source: .prefixLocalLow),
            ],
            wineMatchHints: ["ChronicleRPG"]
        )
        #expect(matched?.dir == "/prefix/drive_c/users/u/AppData/LocalLow/StudioB/ChronicleRPG")

        let ambiguous = SaveLocate.detect(
            engine: "wine",
            wineCandidates: [
                WineSaveCandidate(path: "/prefix/drive_c/users/u/AppData/LocalLow/StudioA/Foo", relativeName: "StudioA/Foo", entries: ["s1.dat"], source: .prefixLocalLow),
                WineSaveCandidate(path: "/prefix/drive_c/users/u/AppData/LocalLow/StudioB/Bar", relativeName: "StudioB/Bar", entries: ["s2.dat"], source: .prefixLocalLow),
            ],
            wineMatchHints: ["UnrelatedTitle"]
        )
        #expect(ambiguous == nil)
    }

    @Test("Wine 存档端到端探测、跳过宿主机符号链接、运行中阻断与备份恢复")
    func wineSaveEndToEndExportImport() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("tsmg-wine-save-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }

        let gameDir = root.appendingPathComponent("MyUnityGame")
        let prefix = root.appendingPathComponent("prefix")
        let localLowProduct = prefix.appendingPathComponent("drive_c/users/crossover/AppData/LocalLow/CircleX/MyUnityGame")
        let outsideHostDocs = root.appendingPathComponent("host-docs/MyUnityGame")
        let exportDir = root.appendingPathComponent("exports")
        try fm.createDirectory(at: gameDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: localLowProduct, withIntermediateDirectories: true)
        try fm.createDirectory(at: outsideHostDocs, withIntermediateDirectories: true)
        try Data("host-secret".utf8).write(to: outsideHostDocs.appendingPathComponent("secret.sav"))

        // 模拟 Wine 将 Documents 符号链接到宿主机目录，确保只读扫描绝不越界
        let userDir = prefix.appendingPathComponent("drive_c/users/crossover")
        try fm.createSymbolicLink(
            atPath: userDir.appendingPathComponent("Documents").path,
            withDestinationPath: root.appendingPathComponent("host-docs").path
        )

        let saveFile = localLowProduct.appendingPathComponent("save1.es3")
        let configFile = localLowProduct.appendingPathComponent("settings.ini")
        let logFile = localLowProduct.appendingPathComponent("Player.log")
        try Data("original-progress-v1".utf8).write(to: saveFile)
        try Data("volume=80".utf8).write(to: configFile)
        try Data("unity-log".utf8).write(to: logFile)

        let listing = SaveStore.list(
            gamePath: gameDir.path,
            engine: "wine",
            winePrefix: prefix.path,
            gameTitle: "MyUnityGame"
        )
        #expect(listing.dir == localLowProduct.path)
        #expect(listing.items.map(\.name).contains("save1.es3"))
        #expect(listing.items.map(\.name).contains("settings.ini"))
        #expect(!listing.items.map(\.name).contains("Player.log"))

        // 运行中必须禁止导出与导入
        let blockedExport = SaveArchiveIO.export(
            gamePath: gameDir.path, engine: "wine", gameTitle: "MyUnityGame",
            outputDir: exportDir.path, isRunning: true, winePrefix: prefix.path
        )
        if case .failure(.blocked(.running)) = blockedExport {
            // expected
        } else {
            Issue.record("运行中导出应被阻断")
        }

        // 正常导出
        let exported = try SaveArchiveIO.export(
            gamePath: gameDir.path, engine: "wine", gameTitle: "MyUnityGame",
            outputDir: exportDir.path, isRunning: false, winePrefix: prefix.path
        ).get()
        #expect(exported.fileCount >= 2)

        // 修改原存档后导入，验证自动备份 .tsumigeya-bak 且不覆盖已有备份
        try Data("modified-progress-v2".utf8).write(to: saveFile)
        let imported = try SaveArchiveIO.importArchive(
            archivePath: exported.archivePath,
            gamePath: gameDir.path,
            engine: "wine",
            winePrefix: prefix.path,
            gameTitle: "MyUnityGame"
        ).get()
        #expect(imported.files.contains("save1.es3"))
        #expect(imported.backups.contains("save1.es3.tsumigeya-bak"))
        #expect(try Data(contentsOf: saveFile) == Data("original-progress-v1".utf8))
        #expect(try Data(contentsOf: localLowProduct.appendingPathComponent("save1.es3.tsumigeya-bak")) == Data("modified-progress-v2".utf8))

        // 再次修改并导入，已有 .tsumigeya-bak 绝不能被覆盖
        try Data("modified-progress-v3".utf8).write(to: saveFile)
        _ = try SaveArchiveIO.importArchive(
            archivePath: exported.archivePath,
            gamePath: gameDir.path,
            engine: "wine",
            winePrefix: prefix.path,
            gameTitle: "MyUnityGame"
        ).get()
        #expect(try Data(contentsOf: localLowProduct.appendingPathComponent("save1.es3.tsumigeya-bak")) == Data("modified-progress-v2".utf8))
    }
}
