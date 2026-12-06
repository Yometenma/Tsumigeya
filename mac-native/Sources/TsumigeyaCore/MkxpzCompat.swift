// mkxp-z 内置兼容预载补丁：
// 解决上游 kawariki/libs/Win32API.rb 三个会导致 RGSS 游戏闪退或掉帧的问题：
// 1. 对小写开头的函数名（如 mouse_event、keybd_event）调用 const_defined? 抛 NameError 闪退；
// 2. 剥离 .dll 后缀切片写反且未忽略大小写，导致 User32.dll / KERNEL32.DLL 匹配不到；
// 3. 未实现 API 的桩函数每次调用都写 stdout 并返回 nil（每帧轮询的 WFExit 等会高频刷屏）。
import Foundation

public enum MkxpzCompat {

    public static let fileName = "tsumigeya-compat.rb"

    /// 补丁脚本写入路径（位于 mkxpz 模块目录下，不修改任何游戏目录原文件）。
    public static func scriptPath(dataDir: String) -> String {
        (BinaryPaths.moduleDir(dataDir, "mkxpz") as NSString)
            .appendingPathComponent(fileName)
    }

    /// 写出（或按内容更新）兼容补丁脚本；若路径含非 ASCII，改通过 ASCII 符号链接返回，
    /// 避免 mkxp-z 读 preloadScript 报编码错误。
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

    /// 判断当前预加载列表是否包含 kawariki 兼容层。
    public static func usesKawariki(_ existing: [JSONValue]) -> Bool {
        existing.contains { $0.stringValue?.lowercased().contains("kawariki") == true }
    }

    /// 把兼容补丁插到 preloadScript 列表里紧跟 kawariki 之后的位置（幂等、不重复、保留用户脚本）。
    /// 若用户显式去掉了 kawariki，则原样保留其预加载列表，不强行注入。
    public static func injectIntoPreload(_ existing: [JSONValue], compatPath: String) -> [JSONValue] {
        let filtered = existing.filter { item in
            guard let path = item.stringValue else { return true }
            return path != compatPath && (path as NSString).lastPathComponent != fileName
        }
        guard let kawarikiIdx = filtered.lastIndex(where: {
            $0.stringValue?.lowercased().contains("kawariki") == true
        }) else {
            return filtered
        }
        var out = filtered
        out.insert(.string(compatPath), at: kawarikiIdx + 1)
        return out
    }

    /// 兼容补丁源码（纯 LF，兼容 Ruby 3.1 / mkxp-z）。
    public static let rubySource: String = #"""
    # Tsumigeya mkxp-z Win32API compatibility patch (auto-managed).
    module TsumigeyaMkxpCompat
      class SafeStub
        def call(*_args)
          nil
        end
        alias Call call
      end

      @patched = false
      @warned = {}
      @stubs = {}

      def self.patch_win32api!
        return if @patched
        return unless defined?(::Win32API) && ::Win32API.const_defined?(:Libraries, false)

        @patched = true
        libs = ::Win32API::Libraries
        downcased = {}
        libs.each { |k, v| downcased[k.to_s.downcase] = v }

        if (k32 = downcased["kernel32"]) && !k32.const_defined?(:RtlZeroMemory, false)
          k32.const_set(:RtlZeroMemory, ->(buf, len) {
            if buf.is_a?(String) && len.is_a?(Integer) && len > 0
              n = len < buf.bytesize ? len : buf.bytesize
              i = 0
              while i < n
                buf.setbyte(i, 0)
                i += 1
              end
            end
            0
          })
        end

        if (u32 = downcased["user32"])
          spi = ->(action, _param, out_buf, _win_ini) {
            if action == 0x30 && out_buf.is_a?(String) && out_buf.bytesize >= 16
              w = defined?(::Graphics) && ::Graphics.respond_to?(:width) ? ::Graphics.width : 640
              h = defined?(::Graphics) && ::Graphics.respond_to?(:height) ? ::Graphics.height : 480
              out_buf[0, 16] = [0, 0, w, h].pack("l4")
              return 1
            end
            0
          }
          [:SystemParametersInfo, :SystemParametersInfoA, :SystemParametersInfoW].each do |sym|
            u32.const_set(sym, spi) unless u32.const_defined?(sym, false)
          end
        end

        warned = @warned
        stubs = @stubs

        ::Win32API.define_singleton_method(:new) do |dllname, func, *_rest|
          raw_dll = dllname.to_s
          dll = raw_dll.sub(/\.dll\z/i, "")
          func_s = func.to_s
          lib = libs[dll] || downcased[dll.downcase]

          if lib && func_s.match?(/\A[A-Z][A-Za-z0-9_]*\z/)
            begin
              return lib.const_get(func_s, false) if lib.const_defined?(func_s, false)
            rescue NameError
            end
          end

          key = "#{dll.downcase}##{func_s}"
          unless warned[key]
            warned[key] = true
            if defined?(::Preload) && ::Preload.respond_to?(:print)
              ::Preload.print("Warning: Win32API not implemented (stubbed): #{dll}##{func_s}")
            end
          end
          stubs[key] ||= SafeStub.new
        end
      end

      def self.install!
        patch_win32api!
        if defined?(::Preload) && ::Preload.respond_to?(:require) && !::Preload.respond_to?(:__tsmg_orig_require)
          ::Preload.singleton_class.class_eval do
            alias_method :__tsmg_orig_require, :require
            define_method(:require) do |name|
              res = __tsmg_orig_require(name)
              TsumigeyaMkxpCompat.patch_win32api! if name.to_s.downcase.include?("win32api")
              res
            end
          end
        end
      end
    end

    TsumigeyaMkxpCompat.install!
    """# + "\n"
}
