import Foundation
import Synchronization
import Testing

@testable import TsumigeyaCore

@Suite("Unity BepInEx + XUnity 翻译桥接")
struct XUnityBridgeTests {

    @Test("XUnity 本地翻译桥支持 CustomTranslate 协议并命中去重缓存")
    func bridgeTranslatesAndCaches() async throws {
        let callCount = Mutex(0)
        let server = XUnityBridgeServer { source in
            callCount.withLock { $0 += 1 }
            return "【译】\(source)"
        }
        let port = try await server.start()
        defer { server.stop() }

        let encoded = "こんにちは".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        let url = URL(string: "http://127.0.0.1:\(port)/translate?from=ja&to=zh-CN&text=\(encoded)")!

        let (d1, r1) = try await URLSession.shared.data(from: url)
        #expect((r1 as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(data: d1, encoding: .utf8) == "【译】こんにちは")

        // 第二次命中缓存，不重复触发翻译器
        let (d2, _) = try await URLSession.shared.data(from: url)
        #expect(String(data: d2, encoding: .utf8) == "【译】こんにちは")
        #expect(callCount.withLock { $0 } == 1)
    }

    @Test("XUnityDeployer 识别 Unity 目录、PE 架构并生成标准 INI 配置")
    func deployerDetectsAndWritesConfig() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("tsmg-unity-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        // 构造最小 PE x64 头（MZ + e_lfanew=0x40 + PE\0\0 + 0x8664）
        var pe = Data(repeating: 0, count: 0x46)
        pe[0] = 0x4D; pe[1] = 0x5A
        pe[60] = 0x40
        pe[0x40] = 0x50; pe[0x41] = 0x45
        pe[0x44] = 0x64; pe[0x45] = 0x86
        try pe.write(to: root.appendingPathComponent("UnityPlayer.dll"))

        #expect(XUnityDeployer.isUnityGameDirectory(root.path))
        #expect(XUnityDeployer.detectArchitecture(in: root.path) == .x64)

        let configURL = try XUnityDeployer.writeConfig(in: root.path, bridgePort: 18999, targetLanguage: "zh-CN")
        let ini = try String(contentsOf: configURL, encoding: .utf8)
        #expect(ini.contains("Endpoint=CustomTranslate"))
        #expect(ini.contains("Url=http://127.0.0.1:18999/translate"))
        #expect(ini.contains("Language=zh-CN"))
    }
}
