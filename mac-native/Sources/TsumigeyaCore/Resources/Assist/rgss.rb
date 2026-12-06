# encoding: UTF-8
require 'json'
require 'securerandom'

module TsumigeyaRuntime
  DIRECTORY = File.dirname(__FILE__)
  class << self
    attr_reader :session
    def path(name)
      file = File.join(DIRECTORY, name)
      raise '辅助文件不能是符号链接' if File.symlink?(DIRECTORY) || File.symlink?(file)
      file
    end
    def read(name)
      file = path(name)
      raise '辅助文件过大' if File.size(file) > 32 * 1024 * 1024
      JSON.parse(File.binread(file))
    end
    def write(name, value)
      temp = path(name.sub('.json', '.tmp'))
      File.binwrite(temp, JSON.generate(value))
      File.rename(temp, path(name))
    end
    def clear_cheats
      if @base_fps && defined?(Graphics) && Graphics.respond_to?(:frame_rate=)
        Graphics.frame_rate = @base_fps
      end
      if @orig_move_speed && defined?($game_player) && $game_player
        $game_player.instance_variable_set(:@move_speed, @orig_move_speed) rescue nil
      end
      @locks = {}; @clip = false; @no_encounter = false; @speed = 1; @orig_move_speed = nil
    end
    def reset
      clear_cheats
      @session = SecureRandom.hex(16); @ack = nil; @error = nil
    end
    def clip?; !!@clip; end
    def in_battle?
      scene = defined?(SceneManager) && SceneManager.respond_to?(:scene) ? SceneManager.scene : (defined?($scene) ? $scene : nil)
      !!(scene && scene.class.name == 'Scene_Battle')
    end
    def hook_player
      return unless defined?(Game_Player) && @player_class != Game_Player.object_id
      @player_class = Game_Player.object_id
      if Game_Player.method_defined?(:passable?)
        Game_Player.prepend(Module.new do
          def passable?(*args)
            return true if TsumigeyaRuntime.clip?
            super(*args)
          end
        end)
      elsif Game_Player.method_defined?(:debug_through?)
        Game_Player.prepend(Module.new do
          def debug_through?
            return true if TsumigeyaRuntime.clip?
            super
          end
        end)
      end
    end
    def exec_action(key, value)
      case key
      when 'recover'
        members = $game_party.respond_to?(:members) ? $game_party.members : $game_party.actors
        members.each do |actor|
          if actor.respond_to?(:recover_all)
            actor.recover_all
          else
            actor.hp = actor.respond_to?(:mhp) ? actor.mhp : actor.maxhp if actor.respond_to?(:hp=)
            actor.mp = actor.mmp if actor.respond_to?(:mp=) && actor.respond_to?(:mmp)
            actor.sp = actor.maxsp if actor.respond_to?(:sp=) && actor.respond_to?(:maxsp)
          end
        end
      when 'clip'
        @clip = !!value
        hook_player
      when 'encounter'
        @no_encounter = !!value
        if @no_encounter && defined?($game_player) && $game_player
          $game_player.instance_variable_set(:@encounter_count, 999999) rescue nil
        elsif !@no_encounter && defined?($game_player) && $game_player && $game_player.respond_to?(:make_encounter_count)
          $game_player.make_encounter_count rescue nil
        end
      when 'speed'
        rate = value.to_i
        raise '倍速须在 1 至 5 之间' unless rate.between?(1, 5)
        @base_fps ||= (defined?(Graphics) && Graphics.respond_to?(:frame_rate) ? Graphics.frame_rate : (@config['edition'] == 'XP' ? 40 : 60))
        @speed = rate
        Graphics.frame_rate = @base_fps * @speed if defined?(Graphics) && Graphics.respond_to?(:frame_rate=)
      when 'moveSpeed'
        ms = value.to_i
        raise '移动速度须在 1 至 6 之间' unless ms.between?(1, 6)
        raise '当前不在地图场景' unless defined?($game_player) && $game_player
        @orig_move_speed ||= ($game_player.instance_variable_get(:@move_speed) rescue 4)
        $game_player.instance_variable_set(:@move_speed, ms)
      when 'goldAdd'
        delta = value.to_i
        max_g = $game_party.respond_to?(:max_gold) ? $game_party.max_gold : 9999999
        target = [[$game_party.gold + delta, 0].max, max_g].min
        $game_party.gain_gold(target - $game_party.gold)
      when 'battleWin'
        raise '当前不在战斗中' unless in_battle?
        raise '未找到敌方队伍' unless defined?($game_troop) && $game_troop
        enemies = $game_troop.respond_to?(:members) ? $game_troop.members : ($game_troop.respond_to?(:enemies) ? $game_troop.enemies : [])
        enemies.each { |e| e.hp = 0 if e && e.respond_to?(:hp=) }
      when 'battleEscape'
        raise '当前不在战斗中' unless in_battle?
        if defined?(BattleManager) && BattleManager.respond_to?(:process_abort)
          BattleManager.process_abort
        elsif defined?($scene) && $scene && $scene.respond_to?(:battle_end)
          $scene.battle_end(1)
        else
          raise '当前版本不支持直接撤退'
        end
      when 'itemAll'
        # value: { "kind": 0|1|2, "count": 99 }
        kind = value.is_a?(Hash) ? value['kind'].to_i : 0
        want = value.is_a?(Hash) ? value['count'].to_i : 99
        raise '数量须在 0 至 999 之间' unless want.between?(0, 999)
        table = [$data_items, $data_weapons, $data_armors][kind]
        raise '物品分类无效' unless table
        table.each do |item|
          next unless item && item.name && !item.name.empty?
          max = $game_party.respond_to?(:max_item_number) ? $game_party.max_item_number(item) : 99
          target = [want, max].min
          if @config['edition'] == 'XP'
            cur = [$game_party.method(:item_number), $game_party.method(:weapon_number), $game_party.method(:armor_number)][kind].call(item.id)
            [$game_party.method(:gain_item), $game_party.method(:gain_weapon), $game_party.method(:gain_armor)][kind].call(item.id, target - cur)
          else
            cur = $game_party.item_number(item)
            $game_party.gain_item(item, target - cur)
          end
        end
      else
        raise '不支持的快捷操作'
      end
    end
    def quick_state
      return {} unless ready?
      ms = defined?($game_player) && $game_player ? ($game_player.instance_variable_get(:@move_speed) rescue 4) : 4
      {
        clip: !!@clip,
        encounter: !!@no_encounter,
        speed: @speed || 1,
        moveSpeed: ms.to_i,
        inBattle: in_battle?,
        gold: $game_party.gold
      }
    end
    def text(value)
      value.encode('UTF-8')
    rescue EncodingError
      value.dup.force_encoding('Windows-31J').encode('UTF-8')
    end
    def translate(value, capture = true)
      return value unless value.is_a?(String) && @config['translation']
      key = text(value)
      return @dictionary[key] if @dictionary.key?(key)
      if capture && key.size.between?(1,4096) && key.match?(/[A-Za-z\p{Han}\p{Hiragana}\p{Katakana}]/) && !@missing_set.key?(key) && !@target_set.key?(key)
        @missing << key
        @missing_set[key] = true
        if @missing.length > 5000
          dropped = @missing.shift
          @missing_set.delete(dropped)
        end
        @missing_dirty = true
      end
      value
    rescue StandardError
      value
    end
    def translate_drawn(value)
      # 逐字窗口会绘制译文的单字；不要把这些碎片重新加入待翻译队列。
      translate(value, !(value.is_a?(String) && text(value).length == 1))
    end
    def with_font(bitmap, value)
      preferred = @config['fontFamily'].is_a?(String) && !@config['fontFamily'].strip.empty? ? @config['fontFamily'].strip : nil
      chosen = if preferred && defined?(Font) && Font.exist?(preferred)
        preferred
      elsif defined?(Font) && Font.exist?('Arial Unicode MS')
        'Arial Unicode MS'
      end
      if @config['translation'] && value.is_a?(String) && text(value).match?(/[\p{Han}\p{Hiragana}\p{Katakana}\u3000-\u303f\uff00-\uffef]/) &&
         chosen && bitmap.respond_to?(:font)
        font = bitmap.font; prior = font.name
        begin
          font.name = chosen
          yield
        ensure
          font.name = prior
        end
      else
        yield
      end
    end
    def translate_message
      return unless @config['translation']
      if @config['edition'] == 'XP' && defined?($game_temp) && $game_temp && $game_temp.message_text.is_a?(String)
        original = $game_temp.message_text
        translated = translate(original)
        $game_temp.message_text = translated == original ? original.split("\n", -1).map { |line| translate(line) }.join("\n") : translated
      elsif defined?($game_message) && $game_message && $game_message.respond_to?(:texts)
        lines = $game_message.texts
        lines.map! { |line| translate(line) } if lines.is_a?(Array)
      end
    end
    def hook_messages
      return unless @config['translation'] && defined?(Window_Message)
      return if @message_class == Window_Message.object_id
      @message_class = Window_Message.object_id
      # XP/VX 常逐字绘制；必须在拆字之前翻译整句，而不是让绘制钩子只看到单个字母。
      [:refresh, :start_message].each do |name|
        next unless Window_Message.method_defined?(name)
        original = Window_Message.instance_method(name)
        flag = "@tsumigeya_message_#{name}"
        wrapper = Module.new do
          define_method(name) do |*args, &block|
            return original.bind(self).call(*args, &block) if instance_variable_get(flag)
            begin
              instance_variable_set(flag, true)
              TsumigeyaRuntime.translate_message
              super(*args, &block)
            ensure
              instance_variable_set(flag, false)
            end
          end
        end
        Window_Message.prepend(wrapper)
      end
    end
    def ready?
      scene = defined?(SceneManager) && SceneManager.respond_to?(:scene) ? SceneManager.scene : (defined?($scene) ? $scene : nil)
      return false if scene && %w[Scene_Title Scene_Load Scene_Gameover].include?(scene.class.name)
      defined?($game_party) && $game_party && defined?($game_variables) && $game_variables && defined?($data_system) && $data_system
    end
    def rows
      return [] unless ready?
      result = [{key:'gold',name:'金钱',value:$game_party.gold}]
      $data_system.variables.each_with_index do |name,i|
        next if i == 0
        value = $game_variables[i]
        next unless value.is_a?(Numeric) && value.finite? && value.abs <= 10**12
        result << {key:"variables:#{i}",name:"变量 #{i} #{text(name)}",value:value}
      end
      $data_system.switches.each_with_index do |name,i|
        result << {key:"switches:#{i}",name:"开关 #{i} #{text(name)}",value:!!$game_switches[i]} if i > 0
      end
      [$data_items, $data_weapons, $data_armors].each_with_index do |items,kind|
        (items || []).each do |item|
          next unless item
          value = if @config['edition'] == 'XP'
            [$game_party.method(:item_number),$game_party.method(:weapon_number),$game_party.method(:armor_number)][kind].call(item.id)
          else
            $game_party.item_number(item)
          end
          result << {key:"item:#{kind}:#{item.id}",name:text(item.name),value:value}
        end
      end
      members = $game_party.respond_to?(:members) ? $game_party.members : $game_party.actors
      members.each do |actor|
        %w[hp mp sp tp level exp].each do |field|
          next unless actor.respond_to?(field)
          val = actor.public_send(field)
          next unless val.is_a?(Numeric) && val.finite?
          result << {key:"actor:#{actor.id}:#{field}",name:"#{text(actor.name)} #{field}",value:val}
        end
      end
      result.first(10000).each { |r| r[:locked] = @locks.key?(r[:key]) }
    end
    def read_value(key)
      return nil unless ready?
      parts = key.split(':')
      id = parts[-1].to_i
      case parts[0]
      when 'gold'
        $game_party.gold
      when 'variables'
        return nil unless id > 0 && id < $data_system.variables.size
        v = $game_variables[id]
        (v.is_a?(Numeric) && v.finite? && v.abs <= 10**12) ? v : nil
      when 'switches'
        return nil unless id > 0 && id < $data_system.switches.size
        !!$game_switches[id]
      when 'item'
        kind = parts[1].to_i
        table = [$data_items, $data_weapons, $data_armors][kind]
        item = table && table[id]
        return nil unless item
        if @config['edition'] == 'XP'
          [$game_party.method(:item_number), $game_party.method(:weapon_number), $game_party.method(:armor_number)][kind].call(item.id)
        else
          $game_party.item_number(item)
        end
      when 'actor'
        actor_id = parts[1].to_i
        field = parts[2]
        return nil unless %w[hp mp sp tp level exp].include?(field)
        members = $game_party.respond_to?(:members) ? $game_party.members : $game_party.actors
        actor = members.find { |a| a && a.id == actor_id }
        return nil unless actor && actor.respond_to?(field)
        val = actor.public_send(field)
        (val.is_a?(Numeric) && val.finite?) ? val : nil
      else
        nil
      end
    end
    def set(key, value)
      old = read_value(key)
      raise '变量不存在或不可编辑' if old.nil?
      if old == true || old == false
        raise '开关只能使用布尔值' unless value == true || value == false
      elsif key.start_with?('variables:')
        raise '请输入有效数值' unless value.is_a?(Numeric) && value.finite? && value.abs <= 10**12
      else
        raise '请输入有效整数' unless value.is_a?(Integer) && value.abs <= 10**12
      end
      parts = key.split(':'); id = parts[-1].to_i
      case parts[0]
      when 'gold'
        raise '金钱超出范围' unless value.between?(0, $game_party.respond_to?(:max_gold) ? $game_party.max_gold : 9999999)
        $game_party.gain_gold(value - old)
      when 'variables' then $game_variables[id] = value
      when 'switches' then $game_switches[id] = value
      when 'item'
        kind = parts[1].to_i; item = [$data_items,$data_weapons,$data_armors][kind][id]
        max = $game_party.respond_to?(:max_item_number) ? $game_party.max_item_number(item) : 99
        raise '物品数量超出范围' unless value.between?(0,max)
        if @config['edition'] == 'XP'
          [$game_party.method(:gain_item),$game_party.method(:gain_weapon),$game_party.method(:gain_armor)][kind].call(id,value-old)
        else
          $game_party.gain_item(item,value-old)
        end
      when 'actor'
        actor = $game_actors[parts[1].to_i]; field = parts[2]
        max = case field
          when 'hp' then actor.respond_to?(:mhp) ? actor.mhp : actor.maxhp
          when 'mp' then actor.respond_to?(:mmp) ? actor.mmp : actor.maxmp
          when 'sp' then actor.maxsp
          when 'tp' then actor.max_tp
          when 'level' then actor.respond_to?(:max_level) ? actor.max_level : 99
          when 'exp' then 999999999
        end
        raise '角色数值超出范围' unless max && value.between?(field == 'level' ? 1 : 0,max)
        if field == 'level' && actor.respond_to?(:change_level)
          actor.change_level(value,false)
        elsif field == 'exp' && actor.respond_to?(:change_exp)
          actor.change_exp(value,false)
        else
          actor.public_send(field+'=',value)
        end
      end
      current = read_value(key)
      raise '游戏插件未接受目标数值，未添加锁定' unless current == value
    end
    def event_text(list, output)
      (list || []).each do |command|
        case command.code
        when 101,401,405 then command.parameters.each { |v| output << text(v) if v.is_a?(String) && command.code != 101 || (v.is_a?(String) && @config['edition'] == 'XP') }
        when 102 then (command.parameters[0] || []).each { |v| output << text(v) if v.is_a?(String) }
        end
      end
    end
    def extract
      output = []
      [$data_actors,$data_classes,$data_skills,$data_items,$data_weapons,$data_armors,$data_enemies,$data_states].each do |table|
        (table || []).each do |row|
          next unless row
          %w[name nickname profile description message1 message2 message3 message4].each { |field| output << text(row.public_send(field)) if row.respond_to?(field) && row.public_send(field).is_a?(String) }
        end
      end
      ($data_common_events || []).each { |event| event_text(event.list,output) if event }
      ($data_troops || []).each { |troop| (troop.pages || []).each { |page| event_text(page.list,output) } if troop }
      ext = {'XP'=>'rxdata','VX'=>'rvdata','VX Ace'=>'rvdata2'}[@config['edition']]
      begin
        infos = load_data("Data/MapInfos.#{ext}")
        infos.keys.sort.first(2000).each do |id|
          map = load_data(format('Data/Map%03d.%s',id,ext))
          map.events.each_value { |event| event.pages.each { |page| event_text(page.list,output) } }
        end
      rescue StandardError
        # 不读取脚本文本；无法读取的加密或自定义地图仍通过实际显示文字捕获。
      end
      output = output.reject { |v| v.strip.empty? || v.size > 4096 }.uniq.first(50000)
      write('extracted.json',output)
    end
    def reload_dictionary
      file = path('translations.json')
      stat = File.stat(file)
      return if @dict_mtime == stat.mtime && @dict_size == stat.size
      next_dictionary = read('translations.json')
      if next_dictionary.is_a?(Hash) && next_dictionary.all? { |k,v| k.is_a?(String) && v.is_a?(String) }
        @dictionary = next_dictionary
        @target_set = {}
        @dictionary.each_value { |v| @target_set[v] = true }
        @dict_mtime = stat.mtime
        @dict_size = stat.size
        before = @missing.length
        @missing.reject! { |s| @dictionary.key?(s) || @target_set.key?(s) }
        if @missing.length != before
          @missing_set = {}
          @missing.each { |s| @missing_set[s] = true }
          @missing_dirty = true
        end
      end
    rescue StandardError
      # 译文损坏不阻断游戏或独立的状态编辑；保留已有字典，稍后重试。
    end
    def tick
      now = Time.now.to_f
      return if now - @last < 0.25
      @last = now
      begin
        reload_dictionary
        hook_messages
        if @missing_dirty
          write('missing.json',@missing)
          @missing_dirty = false
        end
        if ready? && @party != $game_party.object_id
          reset; @party = $game_party.object_id
          extract if @config['translation']
        end
        return unless @config['cheats']
        hook_player
        if @no_encounter && ready? && defined?($game_player) && $game_player
          $game_player.instance_variable_set(:@encounter_count, 999999) rescue nil
        end
        @locks.dup.each do |key,value|
          begin; set(key,value); rescue StandardError; @locks.delete(key); end
        end
        if File.exist?(path('command.json'))
          command = read('command.json')
          if command['id'] != @ack && command['session'] == @session && command['identity'] == @config['identity'] && command['expires'].is_a?(Numeric) && command['expires'].between?(now,now+10)
            @ack = command['id']; @error = nil
            begin
              raise '请先进入游戏或读档' unless ready?
              key = command['key']; action = command['action']; value = command['value']
              case action
              when 'reset' then clear_cheats
              when 'unlock' then @locks.delete(key)
              when 'exec' then exec_action(key, value)
              when 'set','lock'
                set(key,value); @locks.delete(key)
                @locks[key] = value if action == 'lock'
              else raise '不支持的操作'
              end
            rescue StandardError => error
              @error = error.message
            end
          end
        end
        write('state.json',{identity:@config['identity'],session:@session,updated:now,ready:!!ready?,variables:rows,ack:@ack,error:@error,quickState:quick_state})
      rescue StandardError => error
        @error = error.message
      end
    end
    def install
      @config = read('config.json'); @dictionary = {}; @target_set = {}; @missing = []; @missing_set = {}; @missing_dirty = true; @last = 0; reset; reload_dictionary
    end
  end
end
TsumigeyaRuntime.install
module TsumigeyaRuntime
  # 游戏脚本常用 alias 包装原 API；预加载的 prepend 被 alias 捕获时，重入必须直达原实现。
  DRAW_TEXT = Bitmap.instance_method(:draw_text) unless const_defined?(:DRAW_TEXT)
  TEXT_SIZE = Bitmap.instance_method(:text_size) unless const_defined?(:TEXT_SIZE)
  GRAPHICS_UPDATE = Graphics.method(:update) unless const_defined?(:GRAPHICS_UPDATE)
end
module TsumigeyaBitmap
  def draw_text(*arguments)
    return TsumigeyaRuntime::DRAW_TEXT.bind(self).call(*arguments) if @tsumigeya_drawing
    begin
      @tsumigeya_drawing = true
      index = arguments[0].is_a?(Rect) ? 1 : 4
      arguments[index] = TsumigeyaRuntime.translate_drawn(arguments[index]) if arguments.size > index
      TsumigeyaRuntime.with_font(self, arguments[index]) { super(*arguments) }
    ensure
      @tsumigeya_drawing = false
    end
  end
  def text_size(text)
    return TsumigeyaRuntime::TEXT_SIZE.bind(self).call(text) if @tsumigeya_measuring
    begin
      @tsumigeya_measuring = true
      translated = TsumigeyaRuntime.translate_drawn(text)
      TsumigeyaRuntime.with_font(self, translated) { super(translated) }
    ensure
      @tsumigeya_measuring = false
    end
  end
end
Bitmap.prepend(TsumigeyaBitmap)
module TsumigeyaGraphics
  def update(*args)
    return TsumigeyaRuntime::GRAPHICS_UPDATE.call(*args) if @tsumigeya_updating
    begin
      @tsumigeya_updating = true
      TsumigeyaRuntime.tick
      super(*args)
    ensure
      @tsumigeya_updating = false
    end
  end
end
Graphics.singleton_class.prepend(TsumigeyaGraphics)
