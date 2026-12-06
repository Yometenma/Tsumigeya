// CLI：生成一个测试 zip，用于外部工具验证。
//
// 单测只能证明自己读自己写的东西读得出来（错了也可能自洽），必须用独立第三方实现验：
// `unzip`（Info-ZIP）与 Python 的 `zipfile`（CPython 标准库）。
// 两者都能正确读出中文文件名，才证明 UTF-8 标志位与中央目录结构正确。
import Foundation
import TsumigeyaCore

func runZipProbe(to directory: String) -> Int {
    let fm = FileManager.default
    let root = (directory as NSString).appendingPathComponent("zip-probe-\(UUID().uuidString)")
    let savesDir = (root as NSString).appendingPathComponent("saves")
    do {
        try fm.createDirectory(atPath: savesDir, withIntermediateDirectories: true)
    } catch {
        print("❌ 建目录失败：\(error.localizedDescription)")
        return 1
    }

    // 造几个含中日文与空格的文件名（最容易暴露编码问题的形态）
    let contents: [(String, String)] = [
        ("file1.rpgsave", "这是第一个存档的内容"),
        ("中文存档.rpgsave", "中文文件名的内容"),
        ("日本語セーブ.rvdata2", "日文文件名的内容"),
        ("config.rpgsave", "配置"),
        ("lastsave.autobak", "插件写的文件"),   // 第三方插件写入的非标准后缀也需保留
    ]

    var entries: [ZipWriter.Entry] = []
    for (name, text) in contents {
        let path = (savesDir as NSString).appendingPathComponent(name)
        let data = Array(text.utf8)
        do {
            try Data(data).write(to: URL(fileURLWithPath: path))
        } catch {
            print("❌ 写测试文件失败：\(error.localizedDescription)")
            return 1
        }
        entries.append(ZipWriter.Entry(path: "saves/\(name)", data: data))
    }

    let zipPath = (root as NSString).appendingPathComponent("probe.zip")
    if let error = ZipWriter.write(entries: entries, to: zipPath) {
        print("❌ 写 zip 失败：\(error)")
        return 1
    }

    print(zipPath)
    return 0
}
