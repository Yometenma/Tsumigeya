// mkxp-z 内置 Win32API 兼容补丁与旧版 manifest 性能参数合并的行为判据。
import Foundation
import Testing
@testable import TsumigeyaCore

@Suite("mkxp-z 兼容补丁与性能参数")
struct MkxpzCompatTests {

    @Test("injectIntoPreload 把兼容补丁插在 kawariki 之后且幂等去重")
    func injectOrderAndIdempotency() {
        let kawariki = "/data/modules/mkxpz/deps/kawariki/kawariki/preload.rb"
        let userScript = "/games/custom.rb"
        let compat = "/data/modules/mkxpz/tsumigeya-compat.rb"

        let once = MkxpzCompat.injectIntoPreload(
            [.string(kawariki), .string(userScript)],
            compatPath: compat
        )
        #expect(once == [.string(kawariki), .string(compat), .string(userScript)])

        let twice = MkxpzCompat.injectIntoPreload(once, compatPath: compat)
        #expect(twice == once)

        let noKawariki = MkxpzCompat.injectIntoPreload([.string(userScript)], compatPath: compat)
        #expect(noKawariki == [.string(userScript)])
    }

    @Test("mkxpz 启动计划指定 appBundlePath、写出兼容补丁并防护 OpenGL 刷新率倍速失控")
    func launchPlanWritesCompatAndPerformanceArgs() throws {
        let data = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-mkxp-compat-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: data) }

        let kawariki = "\(data.path)/modules/mkxpz/deps/kawariki/kawariki/preload.rb"
        let fake = FakeFS([BinaryPaths.mkxpzBinary(data.path)])

        // ① Metal 开启时透传 syncToRefreshrate 与 frameSkip，且 appBundlePath 指向 Z-Universal.app
        let metalCtx = LaunchContext(
            folder: "/games/demo",
            gamePath: "/games/demo/Game.exe",
            gameArgs: [
                "rgssVersion": .string("3"),
                "fullscreen": .bool(false),
                "vsync": .bool(false),
                "preferMetalRenderer": .bool(true),
                "syncToRefreshrate": .bool(true),
                "frameSkip": .bool(true),
                "preloadScript": .array([.string(kawariki)]),
            ],
            gameTitle: "Demo",
            dataDir: data.path,
            arch: "arm64"
        )
        guard case .success(let plan) = LaunchPlanner.plan(
            engine: "mkxpz", context: metalCtx, fileExists: fake.exists
        ) else {
            Issue.record("mkxpz 启动计划应该成功")
            return
        }
        #expect(plan.appBundlePath == BinaryPaths.mkxpzAppBundle(data.path))

        let compatFile = MkxpzCompat.scriptPath(dataDir: data.path)
        #expect(FileManager.default.fileExists(atPath: compatFile))

        let configData = try Data(contentsOf: URL(fileURLWithPath: BinaryPaths.mkxpzConfigPath(data.path)))
        let parsed = try JSONDecoder().decode([String: JSONValue].self, from: configData)
        #expect(parsed["preferMetalRenderer"] == .bool(true))
        #expect(parsed["syncToRefreshrate"] == .bool(true))
        #expect(parsed["frameSkip"] == .bool(true))

        let preloads = parsed["preloadScript"]?.arrayValue?.compactMap(\.stringValue) ?? []
        #expect(preloads.count == 2)
        #expect(preloads[0] == kawariki)
        #expect(preloads[1].hasSuffix(MkxpzCompat.fileName))

        // ② 关闭 Metal（OpenGL）时强制禁用 syncToRefreshrate，防止无交换间隔限帧触发倍速失控
        let glCtx = LaunchContext(
            folder: "/games/demo",
            gamePath: "/games/demo/Game.exe",
            gameArgs: [
                "rgssVersion": .string("3"),
                "preferMetalRenderer": .bool(false),
                "syncToRefreshrate": .bool(true),
                "frameSkip": .bool(false),
            ],
            gameTitle: "Demo",
            dataDir: data.path,
            arch: "arm64"
        )
        let glConfig = MkxpzConfig.build(
            context: glCtx, folder: "/games/demo", rgssVersion: 3, rtpDirs: [])
        #expect(glConfig["preferMetalRenderer"] == .bool(false))
        #expect(glConfig["syncToRefreshrate"] == .bool(false))
    }

    @Test("旧版磁盘 mkxpz manifest 加载时自动补入性能参数且不改写原文件")
    func legacyManifestMergesNewPerformanceArgsWithoutMutatingDisk() throws {
        let data = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-mkxp-manifest-\(UUID().uuidString)")
        let modDir = data.appendingPathComponent("modules/mkxpz")
        try FileManager.default.createDirectory(at: modDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: data) }

        let legacyJSON = """
        {
          "name": "mkxp-z",
          "version": "1.1.5",
          "gameArgs": {
            "rgssVersion": { "type": "dropdown", "label": "RGSS Version", "default": "0" },
            "fullscreen": { "type": "boolean", "label": "Start in Fullscreen", "default": false },
            "vsync": { "type": "boolean", "label": "VSync", "default": false },
            "windowTitle": { "type": "string", "label": "Window Title Override", "default": "" }
          }
        }
        """
        let manifestURL = modDir.appendingPathComponent("manifest.json")
        let rawBytes = Data(legacyJSON.utf8)
        try rawBytes.write(to: manifestURL)

        let manifest = try #require(ManifestStore.load(dataDir: data.path, engine: "mkxpz"))
        let expectedNewKeys = ["preferMetalRenderer", "syncToRefreshrate", "frameSkip"]
        for key in expectedNewKeys {
            #expect(manifest.gameArgs[key] != nil, "应自动补入 \(key)")
            let label = EngineArgsLabels.label(
                engine: "mkxpz", key: key, manifestLabel: manifest.gameArgs[key]?.label)
            let hasCJK = label.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
            #expect(hasCJK, "参数 \(key) 应有中文标签，实际：\(label)")
        }
        #expect(manifest.gameArgs["preferMetalRenderer"]?.defaultValue == .bool(true))
        #expect(manifest.gameArgs["YJITEnable"] == nil)
        #expect(manifest.gameArgs["displayFPS"] == nil)

        let order = manifest.orderedGameArgs.map(\.name)
        let vsyncIdx = try #require(order.firstIndex(of: "vsync"))
        let metalIdx = try #require(order.firstIndex(of: "preferMetalRenderer"))
        #expect(metalIdx == vsyncIdx + 1)

        // 只在内存中补全，不能悄悄修改磁盘上的原 manifest.json
        #expect(try Data(contentsOf: manifestURL) == rawBytes)
    }

    @Test("真实 Ruby 行为：修复小写 Win32API 闪退、大小写 DLL 匹配、RtlZeroMemory 与静音去重日志")
    func rubyCompatPatchPreventsLowercaseCrashAndStubSpam() throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/ruby") else { return }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-mkxp-ruby-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let compatPath = dir.appendingPathComponent("tsumigeya-compat.rb")
        try MkxpzCompat.rubySource.write(to: compatPath, atomically: true, encoding: .utf8)

        let harness = #"""
        $printed = []
        module Preload
          def self.print(text)
            $printed << text.to_s
          end
          def self.require(name)
            return unless name.include?("Win32API")
            eval <<~'RUBY'
              module ::Win32API
                module User32
                  FindWindow = ->(_cls, _wnd) { 1 }
                end
                module Kernel32
                end
                Libraries = { "user32" => User32, "kernel32" => Kernel32 }
                def self.new(dllname, func, *rest)
                  dllname = dllname[0...-4] if dllname[0...-4] == ".dll"
                  lib = Libraries[dllname]
                  return lib.const_get(func, false) if lib.const_defined?(func, false) unless lib.nil?
                  Preload.print("Warning: Win32API not implemented: #{dllname}##{func}")
                  return ->(*args){ Preload.print "(STUB) #{dllname}##{func}: #{args}" }
                end
              end
            RUBY
          end
        end

        load ARGV[0]
        # 模拟 kawariki 延后加载 Win32API.rb
        Preload.require("Win32API.rb")

        # 1. 小写函数名不再抛 NameError: wrong constant name mouse_event
        me = Win32API.new("user32", "mouse_event", "lllll", "v")
        raise "mouse_event should return nil" unless me.call(0, 0, 0, 0, 0).nil?
        raise "Call alias failed" unless me.Call(0).nil?

        # 2. 大小写混合 + .dll 后缀能正确匹配到 User32::FindWindow
        fw = Win32API.new("User32.DLL", "FindWindow", "pp", "l")
        raise "FindWindow mismatch" unless fw.call("RGSS Player", "") == 1

        # 3. 高频未实现 API（如 WFExit#getToExit）每帧调用不再刷屏，且保持与 kawariki 一致的 nil 返回值
        wf = Win32API.new("WFExit", "getToExit", "v", "l")
        10.times { raise "stub should return nil" unless wf.call.nil? }
        wf_logs = $printed.select { |line| line.include?("WFExit#getToExit") }
        raise "expected 1 warning, got #{wf_logs.size}" unless wf_logs.size == 1

        # 4. SystemParametersInfo(SPI_GETWORKAREA = 0x30) 填充桌面工作区并返回 1（防止エセフルスクリーン报错）
        rect_buf = [0, 0, 0, 0].pack("l4")
        spi = Win32API.new("user32", "SystemParametersInfo", "iipi", "i")
        raise "SPI should return 1" unless spi.call(0x30, 0, rect_buf, 0) == 1
        vals = rect_buf.unpack("l4")
        raise "SPI rect invalid: #{vals.inspect}" unless vals[2] > 0 && vals[3] > 0

        # 5. RtlZeroMemory 原地清零缓冲区并返回 0
        buf = "ABCD".dup
        rzm = Win32API.new("KERNEL32.dll", "RtlZeroMemory", "pl", "l")
        raise "RtlZeroMemory return" unless rzm.call(buf, 2) == 0
        raise "RtlZeroMemory bytes: #{buf.bytes.inspect}" unless buf.bytes == [0, 0, 67, 68]

        puts "ALL_RUBY_CHECKS_OK"
        """#
        let harnessPath = dir.appendingPathComponent("harness.rb")
        try harness.write(to: harnessPath, atomically: true, encoding: .utf8)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        proc.arguments = [harnessPath.path, compatPath.path]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        try proc.run()
        proc.waitUntilExit()

        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(proc.terminationStatus == 0, "Ruby 测试失败：\n\(out)")
        #expect(out.contains("ALL_RUBY_CHECKS_OK"), "输出异常：\n\(out)")
    }
}
