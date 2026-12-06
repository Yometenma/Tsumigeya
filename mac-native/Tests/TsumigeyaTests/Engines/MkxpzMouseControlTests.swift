// mkxp-z 内置 RGSS 鼠标操作预载脚本的配置注入、manifest 合并与真实 Ruby 行为判据。
import Foundation
import Testing
@testable import TsumigeyaCore

@Suite("mkxp-z 鼠标操作预载脚本")
struct MkxpzMouseControlTests {

    @Test("injectIntoPreload 与 stripFromPreload 幂等去重且保留其他脚本")
    func preloadInjectionAndStripping() {
        let kawariki = "/data/modules/mkxpz/deps/kawariki/kawariki/preload.rb"
        let compat = "/data/modules/mkxpz/tsumigeya-compat.rb"
        let mouse = "/data/modules/mkxpz/tsumigeya-mouse.rb"
        let oldMouse = "/old/path/tsumigeya-mouse.rb"

        let injected = MkxpzMouseControl.injectIntoPreload(
            [.string(kawariki), .string(oldMouse), .string(compat)],
            mousePath: mouse
        )
        #expect(injected == [.string(kawariki), .string(compat), .string(mouse)])

        let again = MkxpzMouseControl.injectIntoPreload(injected, mousePath: mouse)
        #expect(again == injected)

        let stripped = MkxpzMouseControl.stripFromPreload(injected)
        #expect(stripped == [.string(kawariki), .string(compat)])
    }

    @Test("LaunchPlanner 按 mouseControl 与 mouseMapMove 注入脚本与环境变量且不透传进 mkxp.json")
    func launchPlanTogglesMouseControlCleanly() throws {
        let data = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-mkxp-mouse-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: data) }

        let kawariki = "\(data.path)/modules/mkxpz/deps/kawariki/kawariki/preload.rb"
        let fake = FakeFS([BinaryPaths.mkxpzBinary(data.path)])

        // ① 开启鼠标操作 + 开启地图点击移动
        let onCtx = LaunchContext(
            folder: "/games/demo",
            gamePath: "/games/demo/Game.exe",
            gameArgs: [
                "rgssVersion": .string("3"),
                "mouseControl": .bool(true),
                "mouseMapMove": .bool(true),
                "preloadScript": .array([.string(kawariki)]),
            ],
            gameTitle: "Demo",
            dataDir: data.path,
            arch: "arm64"
        )
        guard case .success(let onPlan) = LaunchPlanner.plan(
            engine: "mkxpz", context: onCtx, fileExists: fake.exists
        ) else {
            Issue.record("开启鼠标操作时启动计划应成功")
            return
        }
        #expect(onPlan.environment[MkxpzMouseControl.mapMoveEnvKey] == "1")
        #expect(FileManager.default.fileExists(atPath: MkxpzMouseControl.scriptPath(dataDir: data.path)))

        let onData = try Data(contentsOf: URL(fileURLWithPath: BinaryPaths.mkxpzConfigPath(data.path)))
        let onParsed = try JSONDecoder().decode([String: JSONValue].self, from: onData)
        #expect(onParsed["mouseControl"] == nil)
        #expect(onParsed["mouseMapMove"] == nil)
        let onPreloads = onParsed["preloadScript"]?.arrayValue?.compactMap(\.stringValue) ?? []
        #expect(onPreloads.last?.hasSuffix(MkxpzMouseControl.fileName) == true)

        // ② 开启鼠标操作 + 关闭地图点击移动
        let noMapCtx = LaunchContext(
            folder: "/games/demo",
            gamePath: "/games/demo/Game.exe",
            gameArgs: [
                "rgssVersion": .string("3"),
                "mouseControl": .bool(true),
                "mouseMapMove": .bool(false),
                "preloadScript": .array([.string(kawariki)]),
            ],
            gameTitle: "Demo",
            dataDir: data.path,
            arch: "arm64"
        )
        guard case .success(let noMapPlan) = LaunchPlanner.plan(
            engine: "mkxpz", context: noMapCtx, fileExists: fake.exists
        ) else {
            Issue.record("关闭地图点击移动时启动计划应成功")
            return
        }
        #expect(noMapPlan.environment[MkxpzMouseControl.mapMoveEnvKey] == "0")

        // ③ 关闭鼠标操作：不设环境变量且剥离残留脚本
        let offCtx = LaunchContext(
            folder: "/games/demo",
            gamePath: "/games/demo/Game.exe",
            gameArgs: [
                "rgssVersion": .string("3"),
                "mouseControl": .bool(false),
                "preloadScript": .array([.string(kawariki), .string(MkxpzMouseControl.scriptPath(dataDir: data.path))]),
            ],
            gameTitle: "Demo",
            dataDir: data.path,
            arch: "arm64"
        )
        guard case .success(let offPlan) = LaunchPlanner.plan(
            engine: "mkxpz", context: offCtx, fileExists: fake.exists
        ) else {
            Issue.record("关闭鼠标操作时启动计划应成功")
            return
        }
        #expect(offPlan.environment[MkxpzMouseControl.mapMoveEnvKey] == nil)
        let offData = try Data(contentsOf: URL(fileURLWithPath: BinaryPaths.mkxpzConfigPath(data.path)))
        let offParsed = try JSONDecoder().decode([String: JSONValue].self, from: offData)
        let offPreloads = offParsed["preloadScript"]?.arrayValue?.compactMap(\.stringValue) ?? []
        #expect(!offPreloads.contains { $0.hasSuffix(MkxpzMouseControl.fileName) })
    }

    @Test("旧版 manifest 自动补入 mouseControl / mouseMapMove 且归入常用设置")
    func legacyManifestMergesMouseArgs() throws {
        let data = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-mkxp-mouse-manifest-\(UUID().uuidString)")
        let modDir = data.appendingPathComponent("modules/mkxpz")
        try FileManager.default.createDirectory(at: modDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: data) }

        let legacyJSON = """
        {
          "name": "mkxp-z",
          "version": "1.1.5",
          "gameArgs": {
            "fullscreen": { "type": "boolean", "label": "Start in Fullscreen", "default": false },
            "vsync": { "type": "boolean", "label": "VSync", "default": false }
          }
        }
        """
        try Data(legacyJSON.utf8).write(to: modDir.appendingPathComponent("manifest.json"))

        let manifest = try #require(ManifestStore.load(dataDir: data.path, engine: "mkxpz"))
        #expect(manifest.gameArgs["mouseControl"]?.defaultValue == .bool(false))
        #expect(manifest.gameArgs["mouseMapMove"]?.defaultValue == .bool(true))
        #expect(!EngineArgsLabels.isAdvanced(engine: "mkxpz", key: "mouseControl"))
        #expect(!EngineArgsLabels.isAdvanced(engine: "mkxpz", key: "mouseMapMove"))
        #expect(EngineArgsLabels.hint(engine: "mkxpz", key: "mouseControl") != nil)
        #expect(EngineArgsLabels.hint(engine: "mkxpz", key: "mouseMapMove") != nil)
    }

    @Test("真实 Ruby 行为：菜单点选/滚轮、右键取消、对话推进与地图绕障寻路")
    func rubyMouseControlBehavior() throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/ruby") else { return }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tsmg-mkxp-mouse-ruby-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let scriptPath = dir.appendingPathComponent(MkxpzMouseControl.fileName)
        try MkxpzMouseControl.rubySource.write(to: scriptPath, atomically: true, encoding: .utf8)

        let harness = #"""
        Rect = Struct.new(:x, :y, :width, :height)
        module Graphics
          def self.width; 640; end
          def self.height; 480; end
        end

        module Input
          UP = 8; DOWN = 2; LEFT = 4; RIGHT = 6; B = 12; C = 13
          MOUSELEFT = 101; MOUSERIGHT = 102
          @mx = 0; @my = 0; @scroll = 0; @in_win = true
          @triggers = {}; @presses = {}
          class << self
            attr_accessor :mx, :my, :scroll, :in_win, :triggers, :presses
            def mouse_x; @mx; end
            def mouse_y; @my; end
            def mouse_in_window; @in_win; end
            def scroll_v; @scroll; end
            def update; end
            def trigger?(k); !!@triggers[k]; end
            def press?(k); !!@presses[k]; end
            def repeat?(k); !!@triggers[k]; end
          end
        end

        load ARGV[0]

        module SceneManager
          def self.scene; @scene; end
          def self.scene=(s); @scene = s; end
        end

        class Window_Selectable
          attr_accessor :x, :y, :width, :height, :ox, :oy, :active, :visible, :openness, :index, :top_row
          attr_reader :ok_called
          def initialize
            @x = 100; @y = 100; @width = 200; @height = 160
            @ox = 0; @oy = 0; @active = true; @visible = true; @openness = 255
            @index = 0; @top_row = 0; @ok_called = []
          end
          def standard_padding; 12; end
          def item_max; 6; end
          def col_max; 1; end
          def row_max; 6; end
          def page_row_max; 4; end
          def item_rect(i); Rect.new(0, i * 24, 176, 24); end
          def select(i); @index = i; end
          def update
            @ok_called << @index if Input.trigger?(Input::C)
          end
        end

        class Window_Message
          attr_accessor :visible, :openness, :choice_window
          attr_reader :advanced
          def initialize
            @visible = true; @openness = 255; @advanced = 0
          end
          def update
            @advanced += 1 if Input.trigger?(Input::C)
          end
        end

        class Game_Map
          attr_reader :width, :height, :display_x, :display_y, :walls, :events_list
          def initialize
            @width = 10; @height = 10; @display_x = 0.0; @display_y = 0.0
            @walls = { [2, 1] => true, [2, 2] => true }
            @events_list = [[4, 1]]
          end
          def round_x(x); x; end
          def round_y(y); y; end
          def events_xy(x, y); @events_list.include?([x, y]) ? [:npc] : []; end
        end

        class Game_Player
          attr_accessor :x, :y, :direction, :move_route_forcing
          def initialize
            @x = 1; @y = 1; @direction = 2; @move_route_forcing = false
          end
          def moving?; false; end
          def movable?; true; end
          def passable?(x, y, d)
            nx = x + (d == 6 ? 1 : d == 4 ? -1 : 0)
            ny = y + (d == 2 ? 1 : d == 8 ? -1 : 0)
            return false if nx < 0 || ny < 0 || nx >= $game_map.width || ny >= $game_map.height
            return false if $game_map.walls[[nx, ny]] || $game_map.events_list.include?([nx, ny])
            true
          end
          def move_straight(d)
            return unless passable?(@x, @y, d)
            @direction = d
            @x += (d == 6 ? 1 : d == 4 ? -1 : 0)
            @y += (d == 2 ? 1 : d == 8 ? -1 : 0)
          end
          def turn_down; @direction = 2; end
          def turn_left; @direction = 4; end
          def turn_right; @direction = 6; end
          def turn_up; @direction = 8; end
          def move_by_input; end
        end

        class Scene_Map
          def update; end
        end

        $game_map = Game_Map.new
        $game_player = Game_Player.new
        $game_message = Struct.new(:busy?).new(false)
        SceneManager.scene = Scene_Map.new

        # 1. 菜单悬停、点击确认与滚轮
        win = Window_Selectable.new
        Input.mx = 130; Input.my = 112 + 24 * 2 + 5 # item 2
        Input.triggers = {}; Input.presses = {}; Input.scroll = -1
        Input.update
        win.update
        raise "hover failed: #{win.index}" unless win.index == 2
        raise "scroll failed: #{win.top_row}" unless win.top_row == 1

        Input.scroll = 0
        win.top_row = 0
        Input.triggers = { Input::MOUSELEFT => true }
        Input.update
        win.update
        raise "click ok failed: #{win.ok_called}" unless win.ok_called == [2]

        # 2. 右键模拟 Input::B
        Input.triggers = { Input::MOUSERIGHT => true }
        Input.update
        raise "right click B failed" unless Input.trigger?(Input::B)

        # 3. 对话框点击推进
        msg = Window_Message.new
        Input.triggers = { Input::MOUSELEFT => true }
        Input.update
        msg.update
        raise "message advance failed: #{msg.advanced}" unless msg.advanced == 1

        # 4. 地图绕墙寻路并停在 NPC (4,1) 旁面向触发交互
        ENV["TSUMIGEYA_MOUSE_MAP_MOVE"] = "1"
        scene = SceneManager.scene
        Input.mx = 4 * 32 + 10; Input.my = 1 * 32 + 10
        Input.triggers = { Input::MOUSELEFT => true }
        Input.update
        scene.update

        interacted = false
        15.times do
          Input.triggers = {}
          Input.update
          $game_player.move_by_input
          interacted = true if Input.trigger?(Input::C)
          break if interacted
        end
        dist = ($game_player.x - 4).abs + ($game_player.y - 1).abs
        raise "pathfind failed: pos=(#{$game_player.x},#{$game_player.y})" unless dist == 1
        raise "interact not triggered" unless interacted

        # 5. TSUMIGEYA_MOUSE_MAP_MOVE=0 时关闭地图点击移动
        ENV["TSUMIGEYA_MOUSE_MAP_MOVE"] = "0"
        start_pos = [$game_player.x, $game_player.y]
        Input.mx = 0 * 32 + 10; Input.my = 0 * 32 + 10
        Input.triggers = { Input::MOUSELEFT => true }
        Input.update
        scene.update
        3.times do
          Input.triggers = {}
          Input.update
          $game_player.move_by_input
        end
        raise "map move should be disabled" unless [$game_player.x, $game_player.y] == start_pos

        puts "OK"
        """#

        let harnessPath = dir.appendingPathComponent("harness.rb")
        try harness.write(to: harnessPath, atomically: true, encoding: .utf8)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        proc.arguments = [harnessPath.path, scriptPath.path]
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()

        let stdout = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(proc.terminationStatus == 0, "Ruby 脚本测试失败：stderr=\(stderr)")
        #expect(stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "OK")
    }
}
