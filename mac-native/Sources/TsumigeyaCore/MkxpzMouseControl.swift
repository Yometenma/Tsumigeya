// mkxp-z 内置 RGSS 鼠标操作预载脚本：
// 利用 mkxp-z 暴露的 Input.mouse_x / mouse_y / MOUSELEFT / MOUSERIGHT / scroll_v，
// 为原本仅支持键盘的 RPG Maker XP / VX / VX Ace 游戏提供菜单点选、对话推进、
// 右键取消与可选的地图点击寻路移动，不修改游戏目录任何原文件。
import Foundation

public enum MkxpzMouseControl {

    public static let fileName = "tsumigeya-mouse.rb"
    public static let mapMoveEnvKey = "TSUMIGEYA_MOUSE_MAP_MOVE"

    /// 鼠标脚本写入路径（位于 mkxpz 模块目录下）。
    public static func scriptPath(dataDir: String) -> String {
        (BinaryPaths.moduleDir(dataDir, "mkxpz") as NSString)
            .appendingPathComponent(fileName)
    }

    /// 写出（或按内容更新）鼠标脚本；路径含非 ASCII 时返回 ASCII 符号链接路径。
    @discardableResult
    public static func ensureScript(
        dataDir: String,
        fileManager: FileManager = .default
    ) throws -> String {
        let target = scriptPath(dataDir: dataDir)
        let dir = (target as NSString).deletingLastPathComponent
        try fileManager.createDirectory(atPath: dir, withIntermediateDirectories: true)

        let expected = Data(rubySource.utf8)
        let existing = fileManager.contents(atPath: target)
        if existing != expected {
            try expected.write(to: URL(fileURLWithPath: target), options: .atomic)
        }

        if AsciiAlias.needsAsciiAlias(target),
           let aliasDir = try? AsciiAlias.ensureAlias(for: dir, fileManager: fileManager) {
            return (aliasDir as NSString).appendingPathComponent(fileName)
        }
        return target
    }

    /// 幂等地把鼠标脚本加入 preloadScript（放在 kawariki 与 compat 之后、不重复）。
    public static func injectIntoPreload(_ existing: [JSONValue], mousePath: String) -> [JSONValue] {
        var filtered = stripFromPreload(existing)
        filtered.append(.string(mousePath))
        return filtered
    }

    /// 从 preloadScript 移除旧的鼠标脚本项（关闭选项时防残留）。
    public static func stripFromPreload(_ existing: [JSONValue]) -> [JSONValue] {
        existing.filter { item in
            guard let path = item.stringValue else { return true }
            return (path as NSString).lastPathComponent != fileName
        }
    }

    /// RGSS 鼠标操作预载脚本（纯 LF，兼容 Ruby 2.6+ 与 mkxp-z Ruby 3.1）。
    public static let rubySource: String = #"""
    # Tsumigeya RGSS mouse control preload script (auto-managed).
    module TsumigeyaMouse
      MAX_SEARCH_NODES = 250
      DIRS = [
        [2, 0, 1],
        [4, -1, 0],
        [6, 1, 0],
        [8, 0, -1]
      ].freeze

      @installed_input = false
      @hooked_selectable = nil
      @hooked_message = nil
      @hooked_map = nil
      @hooked_player = nil
      @hooked_gameover = nil

      @last_x = -1
      @last_y = -1
      @mx = -1
      @my = -1
      @in_window = false
      @mouse_moved = false
      @left_trigger = false
      @left_press = false
      @right_trigger = false
      @scroll_v = 0

      @sim_c = false
      @sim_c_press = false
      @sim_b = false
      @consumed_left = false

      @path = []
      @pending_interact = nil
      @in_input_update = false
      @in_input_query = false

      class << self
        def available?
          defined?(::Input) &&
            ::Input.respond_to?(:mouse_x) &&
            ::Input.respond_to?(:mouse_y) &&
            ::Input.const_defined?(:MOUSELEFT)
        end

        def map_move_enabled?
          ENV["TSUMIGEYA_MOUSE_MAP_MOVE"] != "0"
        end

        def raw_trigger?(key)
          return false unless key && @orig_trigger
          @orig_trigger.call(key)
        rescue StandardError
          false
        end

        def raw_press?(key)
          return false unless key && @orig_press
          @orig_press.call(key)
        rescue StandardError
          false
        end

        def raw_repeat?(key)
          return false unless key && @orig_repeat
          @orig_repeat.call(key)
        rescue StandardError
          false
        end

        def simulated_trigger?(key)
          return true if @sim_c && ::Input.const_defined?(:C) && key == ::Input::C
          return true if @sim_b && ::Input.const_defined?(:B) && key == ::Input::B
          false
        end

        def simulated_press?(key)
          return true if (@sim_c || @sim_c_press) && ::Input.const_defined?(:C) && key == ::Input::C
          return true if @sim_b && ::Input.const_defined?(:B) && key == ::Input::B
          false
        end

        def simulated_repeat?(key)
          simulated_trigger?(key)
        end

        def clear_path!
          @path = []
          @pending_interact = nil
        end

        def rgss_version
          return 3 if defined?(::SceneManager)
          return 2 if defined?(::Vocab)
          1
        end

        def current_scene
          if defined?(::SceneManager) && ::SceneManager.respond_to?(:scene)
            ::SceneManager.scene
          elsif defined?($scene)
            $scene
          end
        end

        def message_busy?
          if defined?($game_message) && $game_message
            return true if $game_message.respond_to?(:busy?) && $game_message.busy?
            return true if $game_message.respond_to?(:visible) && $game_message.visible
          end
          if defined?($game_temp) && $game_temp && $game_temp.respond_to?(:message_window_showing)
            return true if $game_temp.message_window_showing
          end
          false
        rescue StandardError
          false
        end

        def interpreter_running?
          if defined?($game_map) && $game_map && $game_map.respond_to?(:interpreter)
            interp = $game_map.interpreter
            return true if interp && interp.respond_to?(:running?) && interp.running?
          end
          if defined?($game_system) && $game_system && $game_system.respond_to?(:map_interpreter)
            interp = $game_system.map_interpreter
            return true if interp && interp.respond_to?(:running?) && interp.running?
          end
          false
        rescue StandardError
          false
        end

        def keyboard_active?
          [:UP, :DOWN, :LEFT, :RIGHT, :C, :B].each do |sym|
            next unless ::Input.const_defined?(sym)
            return true if raw_press?(::Input.const_get(sym))
          end
          false
        end

        def on_input_update
          return unless available?

          @sim_c = false
          @sim_c_press = false
          @sim_b = false
          @consumed_left = false

          install_game_hooks!

          mx = ::Input.mouse_x.to_i
          my = ::Input.mouse_y.to_i
          @mouse_moved = (mx != @last_x || my != @last_y)
          @last_x = mx
          @last_y = my
          @mx = mx
          @my = my

          w = (defined?(::Graphics) && ::Graphics.respond_to?(:width)) ? ::Graphics.width : 640
          h = (defined?(::Graphics) && ::Graphics.respond_to?(:height)) ? ::Graphics.height : 480
          in_bounds = (mx >= 0 && mx < w && my >= 0 && my < h)
          @in_window = if ::Input.respond_to?(:mouse_in_window)
            ::Input.mouse_in_window && in_bounds
          else
            in_bounds
          end

          left_key = ::Input::MOUSELEFT
          right_key = ::Input.const_defined?(:MOUSERIGHT) ? ::Input::MOUSERIGHT : nil
          @left_trigger = raw_trigger?(left_key)
          @left_press = raw_press?(left_key)
          @right_trigger = right_key ? raw_trigger?(right_key) : false
          @scroll_v = ::Input.respond_to?(:scroll_v) ? ::Input.scroll_v.to_i : 0

          clear_path! if keyboard_active?

          if @right_trigger && @in_window
            clear_path!
            @sim_b = true
          end
        rescue StandardError
          nil
        end

        def handle_selectable(win)
          return unless @in_window
          return unless win.active && win.visible
          return if win.respond_to?(:disposed?) && win.disposed?
          return if win.respond_to?(:openness) && win.openness < 255

          item_max = win.respond_to?(:item_max) ? win.item_max.to_i : 0
          return if item_max <= 0

          vx = 0
          vy = 0
          if win.respond_to?(:viewport) && (vp = win.viewport)
            rect = vp.rect
            return unless @mx >= rect.x && @mx < rect.x + rect.width &&
                          @my >= rect.y && @my < rect.y + rect.height
            vx = rect.x - vp.ox
            vy = rect.y - vp.oy
          end

          pad = win.respond_to?(:standard_padding) ? win.standard_padding.to_i : 16
          cx = vx + win.x + pad
          cy = vy + win.y + pad
          cw = win.width - pad * 2
          ch = win.height - pad * 2
          return if cw <= 0 || ch <= 0
          return unless @mx >= cx && @mx < cx + cw && @my >= cy && @my < cy + ch

          if @scroll_v != 0 && win.respond_to?(:top_row) && win.respond_to?(:top_row=)
            max_top = if win.respond_to?(:top_row_max)
              win.top_row_max
            elsif win.respond_to?(:row_max) && win.respond_to?(:page_row_max)
              [win.row_max - win.page_row_max, 0].max
            else
              0
            end
            new_top = [[win.top_row - @scroll_v, 0].max, max_top].min
            win.top_row = new_top if new_top != win.top_row
          end

          lx = @mx - cx + win.ox
          ly = @my - cy + win.oy
          hit = hit_test_selectable(win, lx, ly, cw, item_max)
          return unless hit && hit >= 0 && hit < item_max

          if @mouse_moved && win.index != hit
            select_window_index(win, hit)
          end

          if @left_trigger && !@consumed_left
            select_window_index(win, hit) if win.index != hit
            @consumed_left = true
            @sim_c = true
          end
        rescue StandardError
          nil
        end

        def hit_test_selectable(win, lx, ly, cw, item_max)
          if win.respond_to?(:item_rect)
            col_max = win.respond_to?(:col_max) ? [win.col_max.to_i, 1].max : 1
            start_idx = win.respond_to?(:top_row) ? [win.top_row.to_i * col_max, 0].max : 0
            page_rows = win.respond_to?(:page_row_max) ? win.page_row_max.to_i : 0
            end_idx = if page_rows > 0
              [start_idx + (page_rows + 2) * col_max, item_max].min
            else
              item_max
            end

            i = start_idx
            while i < end_idx
              r = win.item_rect(i)
              if r && lx >= r.x && lx < r.x + r.width && ly >= r.y && ly < r.y + r.height
                return i
              end
              i += 1
            end
            return nil
          end

          col_max = if win.respond_to?(:column_max)
            [win.column_max.to_i, 1].max
          elsif win.instance_variable_defined?(:@column_max)
            [win.instance_variable_get(:@column_max).to_i, 1].max
          else
            1
          end
          col_w = cw / col_max
          return nil if col_w <= 0
          row_h = 32
          col = (lx / col_w).to_i
          row = (ly / row_h).to_i
          return nil if col < 0 || col >= col_max || row < 0
          idx = row * col_max + col
          idx < item_max ? idx : nil
        end

        def select_window_index(win, idx)
          if win.respond_to?(:select)
            win.select(idx)
          else
            win.index = idx
          end
        end

        def handle_message(win)
          return unless @in_window
          return unless win.visible
          return if win.respond_to?(:disposed?) && win.disposed?
          return if win.respond_to?(:openness) && win.openness < 255

          [:@choice_window, :@number_window, :@item_window].each do |ivar|
            next unless win.instance_variable_defined?(ivar)
            sub = win.instance_variable_get(ivar)
            return if sub && sub.respond_to?(:active) && sub.active
          end

          if @left_trigger && !@consumed_left
            @consumed_left = true
            @sim_c = true
          elsif @left_press
            @sim_c_press = true
          end
        rescue StandardError
          nil
        end

        def handle_gameover
          return unless @in_window
          if @left_trigger && !@consumed_left
            @consumed_left = true
            @sim_c = true
          end
        rescue StandardError
          nil
        end

        def handle_map_click
          return unless map_move_enabled?
          return unless @in_window && @left_trigger && !@consumed_left
          return unless defined?($game_player) && $game_player && defined?($game_map) && $game_map
          return if message_busy? || interpreter_running?
          return if $game_player.respond_to?(:move_route_forcing) && $game_player.move_route_forcing

          @consumed_left = true
          tx, ty = screen_to_map_tile(@mx, @my)
          return unless tx && ty

          px = $game_player.x
          py = $game_player.y
          if tx == px && ty == py
            clear_path!
            @sim_c = true
            return
          end

          if (tx - px).abs + (ty - py).abs == 1 && event_at?(tx, ty) && !player_passable_to?(px, py, tx, ty)
            clear_path!
            turn_player_toward(px, py, tx, ty)
            @sim_c = true
            return
          end

          path, interact = find_path(px, py, tx, ty)
          if path && !path.empty?
            @path = path
            @pending_interact = interact
          elsif interact
            clear_path!
            turn_player_toward(px, py, interact[0], interact[1])
            @sim_c = true
          else
            clear_path!
          end
        rescue StandardError
          clear_path!
        end

        def step_player_path(player)
          return unless map_move_enabled?
          return if @path.empty? && @pending_interact.nil?
          return if message_busy? || interpreter_running?
          return if player.respond_to?(:moving?) && player.moving?
          return if player.respond_to?(:movable?) && !player.movable?
          return if player.respond_to?(:move_route_forcing) && player.move_route_forcing

          if @path.empty?
            if @pending_interact
              ix, iy = @pending_interact
              @pending_interact = nil
              turn_player_toward(player.x, player.y, ix, iy)
              @sim_c = true
            end
            return
          end

          dir = @path.shift
          old_x = player.x
          old_y = player.y
          move_player_dir(player, dir)
          moved = (player.x != old_x || player.y != old_y) || (player.respond_to?(:moving?) && player.moving?)
          unless moved
            clear_path!
          end
        rescue StandardError
          clear_path!
        end

        def screen_to_map_tile(mx, my)
          ver = rgss_version
          dx = $game_map.display_x.to_f
          dy = $game_map.display_y.to_f
          tx = case ver
               when 3 then (dx + mx / 32.0).floor
               when 2 then (dx / 256.0 + mx / 32.0).floor
               else        (dx / 128.0 + mx / 32.0).floor
               end
          ty = case ver
               when 3 then (dy + my / 32.0).floor
               when 2 then (dy / 256.0 + my / 32.0).floor
               else        (dy / 128.0 + my / 32.0).floor
               end
          tx = $game_map.round_x(tx) if $game_map.respond_to?(:round_x)
          ty = $game_map.round_y(ty) if $game_map.respond_to?(:round_y)
          return nil if tx < 0 || ty < 0 || tx >= $game_map.width || ty >= $game_map.height
          [tx, ty]
        end

        def event_at?(x, y)
          if $game_map.respond_to?(:events_xy)
            evts = $game_map.events_xy(x, y)
            return evts && !evts.empty?
          end
          return false unless $game_map.respond_to?(:events) && $game_map.events
          $game_map.events.values.any? { |e| e && e.x == x && e.y == y }
        rescue StandardError
          false
        end

        def player_passable_to?(px, py, tx, ty)
          d = direction_between(px, py, tx, ty)
          return false unless d
          $game_player.passable?(px, py, d)
        rescue StandardError
          false
        end

        def direction_between(x1, y1, x2, y2)
          dx = x2 - x1
          dy = y2 - y1
          if dx.abs >= dy.abs
            dx > 0 ? 6 : (dx < 0 ? 4 : nil)
          else
            dy > 0 ? 2 : (dy < 0 ? 8 : nil)
          end
        end

        def turn_player_toward(px, py, tx, ty)
          d = direction_between(px, py, tx, ty)
          case d
          when 2 then $game_player.turn_down if $game_player.respond_to?(:turn_down)
          when 4 then $game_player.turn_left if $game_player.respond_to?(:turn_left)
          when 6 then $game_player.turn_right if $game_player.respond_to?(:turn_right)
          when 8 then $game_player.turn_up if $game_player.respond_to?(:turn_up)
          end
        end

        def move_player_dir(player, dir)
          if player.respond_to?(:move_straight)
            player.move_straight(dir)
          else
            case dir
            when 2 then player.move_down
            when 4 then player.move_left
            when 6 then player.move_right
            when 8 then player.move_up
            end
          end
        end

        def find_path(sx, sy, gx, gy)
          start = [sx, sy]
          goal = [gx, gy]
          open = [[(gx - sx).abs + (gy - sy).abs, 0, sx, sy]]
          came_from = {}
          g_score = { start => 0 }
          closed = {}

          best_node = start
          best_dist = (gx - sx).abs + (gy - sy).abs
          expanded = 0

          while !open.empty? && expanded < MAX_SEARCH_NODES
            best_i = 0
            i = 1
            while i < open.length
              best_i = i if open[i][0] < open[best_i][0]
              i += 1
            end
            _, g, cx, cy = open.delete_at(best_i)
            cur = [cx, cy]
            next if closed[cur]
            closed[cur] = true
            expanded += 1

            if cur == goal
              return [reconstruct_path(came_from, goal), nil]
            end

            dist = (gx - cx).abs + (gy - cy).abs
            if dist < best_dist
              best_dist = dist
              best_node = cur
            end

            DIRS.each do |d, dx, dy|
              nx = cx + dx
              ny = cy + dy
              nx = $game_map.round_x(nx) if $game_map.respond_to?(:round_x)
              ny = $game_map.round_y(ny) if $game_map.respond_to?(:round_y)
              next if nx < 0 || ny < 0 || nx >= $game_map.width || ny >= $game_map.height
              nxt = [nx, ny]
              next if closed[nxt]
              next unless $game_player.passable?(cx, cy, d)

              ng = g + 1
              if !g_score.key?(nxt) || ng < g_score[nxt]
                g_score[nxt] = ng
                came_from[nxt] = [cur, d]
                f = ng + (gx - nx).abs + (gy - ny).abs
                open << [f, ng, nx, ny]
              end
            end
          end

          if best_node != start
            interact = (best_dist == 1) ? goal : nil
            return [reconstruct_path(came_from, best_node), interact]
          end
          interact = (best_dist == 1) ? goal : nil
          [[], interact]
        end

        def reconstruct_path(came_from, node)
          dirs = []
          cur = node
          while (entry = came_from[cur])
            prev, d = entry
            dirs << d
            cur = prev
          end
          dirs.reverse
        end

        def install_input_hook!
          return if @installed_input || !available?
          @installed_input = true
          @orig_update = ::Input.method(:update) if ::Input.respond_to?(:update)
          @orig_trigger = ::Input.method(:trigger?) if ::Input.respond_to?(:trigger?)
          @orig_press = ::Input.method(:press?) if ::Input.respond_to?(:press?)
          @orig_repeat = ::Input.method(:repeat?) if ::Input.respond_to?(:repeat?)

          mod = Module.new do
            def update(*args)
              if TsumigeyaMouse.instance_variable_get(:@in_input_update)
                orig = TsumigeyaMouse.instance_variable_get(:@orig_update)
                return orig ? orig.call(*args) : super(*args)
              end
              begin
                TsumigeyaMouse.instance_variable_set(:@in_input_update, true)
                res = super(*args)
                TsumigeyaMouse.on_input_update
                res
              ensure
                TsumigeyaMouse.instance_variable_set(:@in_input_update, false)
              end
            end

            def trigger?(key)
              return super(key) if TsumigeyaMouse.instance_variable_get(:@in_input_query)
              begin
                TsumigeyaMouse.instance_variable_set(:@in_input_query, true)
                return true if TsumigeyaMouse.simulated_trigger?(key)
                super(key)
              ensure
                TsumigeyaMouse.instance_variable_set(:@in_input_query, false)
              end
            end

            def press?(key)
              return super(key) if TsumigeyaMouse.instance_variable_get(:@in_input_query)
              begin
                TsumigeyaMouse.instance_variable_set(:@in_input_query, true)
                return true if TsumigeyaMouse.simulated_press?(key)
                super(key)
              ensure
                TsumigeyaMouse.instance_variable_set(:@in_input_query, false)
              end
            end

            def repeat?(key)
              return super(key) if TsumigeyaMouse.instance_variable_get(:@in_input_query)
              begin
                TsumigeyaMouse.instance_variable_set(:@in_input_query, true)
                return true if TsumigeyaMouse.simulated_repeat?(key)
                super(key)
              ensure
                TsumigeyaMouse.instance_variable_set(:@in_input_query, false)
              end
            end
          end
          ::Input.singleton_class.prepend(mod)
        end

        def install_game_hooks!
          if defined?(::Window_Selectable) && @hooked_selectable != ::Window_Selectable.object_id
            @hooked_selectable = ::Window_Selectable.object_id
            if ::Window_Selectable.method_defined?(:update)
              ::Window_Selectable.prepend(Module.new do
                def update(*args)
                  TsumigeyaMouse.handle_selectable(self)
                  super(*args)
                end
              end)
            end
          end

          if defined?(::Window_Message) && @hooked_message != ::Window_Message.object_id
            @hooked_message = ::Window_Message.object_id
            if ::Window_Message.method_defined?(:update)
              ::Window_Message.prepend(Module.new do
                def update(*args)
                  TsumigeyaMouse.handle_message(self)
                  super(*args)
                end
              end)
            end
          end

          if defined?(::Scene_Map) && @hooked_map != ::Scene_Map.object_id
            @hooked_map = ::Scene_Map.object_id
            if ::Scene_Map.method_defined?(:update)
              ::Scene_Map.prepend(Module.new do
                def update(*args)
                  TsumigeyaMouse.handle_map_click
                  super(*args)
                end
              end)
            end
          end

          if defined?(::Game_Player) && @hooked_player != ::Game_Player.object_id
            @hooked_player = ::Game_Player.object_id
            target = ::Game_Player.method_defined?(:move_by_input) ? :move_by_input : :update
            if ::Game_Player.method_defined?(target)
              ::Game_Player.prepend(Module.new do
                define_method(target) do |*args|
                  res = super(*args)
                  TsumigeyaMouse.step_player_path(self)
                  res
                end
              end)
            end
          end

          if defined?(::Scene_Gameover) && @hooked_gameover != ::Scene_Gameover.object_id
            @hooked_gameover = ::Scene_Gameover.object_id
            if ::Scene_Gameover.method_defined?(:update)
              ::Scene_Gameover.prepend(Module.new do
                def update(*args)
                  TsumigeyaMouse.handle_gameover
                  super(*args)
                end
              end)
            end
          end
        end
      end
    end

    TsumigeyaMouse.install_input_hook!
    """# + "\n"
}
