import XCTest
@testable import TsumigeyaCore

final class WineMemoryTrainerTests: XCTestCase {
    func testProcessMatcherPrefersGameExecutableAndSkipsSystem() {
        let processes: [WineMemoryProcess] = [
            .init(pid: 10, name: "services.exe", isSystem: true),
            .init(pid: 20, name: "explorer.exe", isSystem: true),
            .init(pid: 30, name: "Launcher.exe", isSystem: false),
            .init(pid: 40, name: "MyGame.exe", isSystem: false),
        ]

        let matched = WineMemoryProcessMatcher.preferredProcess(
            in: processes,
            gamePath: "/Games/Demo/MyGame.exe",
            executableOverride: nil
        )
        XCTAssertEqual(matched?.pid, 40)

        let overridden = WineMemoryProcessMatcher.preferredProcess(
            in: processes,
            gamePath: "/Games/Demo/MyGame.exe",
            executableOverride: "Launcher.exe"
        )
        XCTAssertEqual(overridden?.pid, 30)

        let fallback = WineMemoryProcessMatcher.preferredProcess(
            in: processes,
            gamePath: "/Games/Demo",
            executableOverride: nil
        )
        XCTAssertEqual(fallback?.pid, 30)
    }

    func testCheatTableStoreRoundTripAndRemove() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-memtest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let empty = try WineCheatTableStore.load(dataDir: tmpDir.path, gameID: "game-1")
        XCTAssertTrue(empty.entries.isEmpty)

        let entry = WineCheatEntry(
            id: "e1",
            label: "金币",
            address: "0x140012340",
            moduleOffset: "Game.exe+12340",
            valueType: .i32,
            value: "99999",
            frozen: true
        )
        let table = WineCheatTable(gameID: "game-1", entries: [entry])
        try WineCheatTableStore.save(table, dataDir: tmpDir.path)

        let loaded = try WineCheatTableStore.load(dataDir: tmpDir.path, gameID: "game-1")
        XCTAssertEqual(loaded, table)

        let exported = try WineCheatTableStore.exportData(table)
        let imported = try WineCheatTableStore.importData(exported, gameID: "game-2")
        XCTAssertEqual(imported.gameID, "game-2")
        XCTAssertEqual(imported.entries, [entry])

        XCTAssertThrowsError(try WineCheatTableStore.importData(Data("not-json".utf8), gameID: "game-2"))

        WineCheatTableStore.remove(dataDir: tmpDir.path, gameID: "game-1")
        let afterRemove = try WineCheatTableStore.load(dataDir: tmpDir.path, gameID: "game-1")
        XCTAssertTrue(afterRemove.entries.isEmpty)
    }

    func testCompareModesAndValueTypes() {
        XCTAssertTrue(WineMemoryValueType.i32.isNumeric)
        XCTAssertTrue(WineMemoryValueType.i32.supportsHexInput)
        XCTAssertTrue(WineMemoryValueType.f32.isNumeric)
        XCTAssertFalse(WineMemoryValueType.f32.supportsHexInput)
        XCTAssertFalse(WineMemoryValueType.utf8.isNumeric)
        XCTAssertFalse(WineMemoryValueType.aob.isNumeric)

        XCTAssertEqual(WineMemoryCompareMode.firstScanOptions(for: .utf8), [.exact])
        XCTAssertTrue(WineMemoryCompareMode.firstScanOptions(for: .i32).contains(.unknown))
        XCTAssertTrue(WineMemoryCompareMode.nextScanOptions.contains(.increasedBy))
        XCTAssertTrue(WineMemoryCompareMode.between.needsRange)
        XCTAssertTrue(WineMemoryCompareMode.exact.needsSingleValue)
        XCTAssertFalse(WineMemoryCompareMode.unknown.needsSingleValue)
    }

    #if os(macOS)
    func testBundledHelperExecutableExists() {
        let path = WineMemoryHelperLauncher.helperExecutablePath()
        XCTAssertNotNil(path)
        if let path {
            XCTAssertTrue(FileManager.default.fileExists(atPath: path))
            XCTAssertTrue(WineRuntime.isExecutable(path))
        }
    }
    #endif
}
