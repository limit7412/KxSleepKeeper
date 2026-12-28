require "json"
require "log"

require "./repository"

module Driver
  # SteamVR の設定ファイルと、付属の vrpathreg で登録を読み書きする Registry 実装。
  #
  # 読むのは OpenVR 標準のパス設定ファイル（openvrpaths.vrpath）である。
  # 書くのは vrpathreg に任せる。このファイルは SteamVR とほかのアプリも書くので、
  # 形式の変化や書き込みの重なりへの備えを、付属の道具に預ける。
  class VrpathRegistry < Registry
    Log = ::Log.for("driver")

    # vrpathreg を待つ上限。設定ファイルを 1 つ書き直すだけの道具で、ふつうは一瞬で終わる。
    TIMEOUT = 10.seconds

    # 道具を動かす手段。実行ファイルのパスと引数を受け取り、終了コードを返す。動かせなければ nil を返す。
    alias Runner = Proc(String, Array(String), Int32?)

    # CreateProcessW の dwCreationFlags。コンソールの窓を作らない。
    CREATE_NO_WINDOW = 0x08000000_u32
    WAIT_OBJECT_0    =          0_u32
    # 止めた道具が終わり切るのを待つ上限（ミリ秒）。
    TERMINATE_WAIT_MS = 5000_u32

    def initialize(
      @config_path : String,
      @runner : Runner = ->(executable : String, arguments : Array(String)) { VrpathRegistry.run(executable, arguments) },
    )
    end

    # OpenVR 標準のパス設定ファイルの場所。
    def self.default_config_path : String
      base = ENV["LOCALAPPDATA"]? || File.join(Path.home.to_s, ".local", "share")
      File.join(base, "openvr", "openvrpaths.vrpath")
    end

    def available? : Bool
      !tool.nil?
    end

    def drivers : Array(String)
      list = config.try(&.["external_drivers"]?).try(&.as_a?)
      return [] of String unless list

      list.compact_map(&.as_s?)
    end

    def add(path : String) : Bool
      run("adddriver", path)
    end

    def remove(path : String) : Bool
      run("removedriver", path)
    end

    private def run(command : String, path : String) : Bool
      executable = tool
      return false unless executable

      code = @runner.call(executable, [command, path])
      Log.info { "vrpathreg #{command} の終了コード: #{code.inspect}" }
      code == 0
    end

    # SteamVR に付属する vrpathreg。見つからなければ nil を返す。
    private def tool : String?
      runtimes = config.try(&.["runtime"]?).try(&.as_a?)
      return nil unless runtimes

      runtimes.compact_map(&.as_s?).each do |runtime|
        candidate = File.join(runtime, "bin", "win64", "vrpathreg.exe")
        return candidate if File.file?(candidate)
      end
      nil
    end

    # 設定ファイルの中身。無いか読めなければ nil を返す。SteamVR を一度も起動していなければ、ファイルが無い。
    private def config : JSON::Any?
      return nil unless File.file?(@config_path)

      JSON.parse(File.read(@config_path))
    rescue exception : JSON::ParseException | IO::Error | File::Error
      Log.warn(exception: exception) { "SteamVR のパス設定ファイルを読めなかった: #{@config_path}" }
      nil
    end

    # 道具を、コンソールの窓を出さずに動かして、終わるまで待つ。
    #
    # 標準ライブラリの Process は使わない。この本体はコンソールを持たないので、
    # コンソールの道具をそのまま動かすと、黒い窓が一瞬デスクトップへ出る。
    def self.run(executable : String, arguments : Array(String)) : Int32?
      {% if flag?(:windows) %}
        # CreateProcessW は渡したコマンドラインを書き換えることがあるので、書き換えてよい領域で渡す。
        line = ([executable] + arguments).map { |part| quote(part) }.join(' ').to_utf16
        buffer = Slice(UInt16).new(line.size + 1)
        line.copy_to(buffer)

        startup = LibC::STARTUPINFOW.new
        startup.cb = sizeof(LibC::STARTUPINFOW).to_u32
        info = LibC::PROCESS_INFORMATION.new
        created = LibC.CreateProcessW(
          nil, buffer.to_unsafe, nil, nil, 0, CREATE_NO_WINDOW, nil, nil, pointerof(startup), pointerof(info))
        return nil if created == 0

        begin
          unless LibC.WaitForSingleObject(info.hProcess, TIMEOUT.total_milliseconds.to_u32) == WAIT_OBJECT_0
            # 止めてから戻る。動かしたまま戻ると、失敗として片付けたあとで登録が書き換わる。
            # 呼び出し元は、失敗したと聞いて書き出したフォルダを消すことがあり、消したフォルダが登録先になる。
            Log.warn { "vrpathreg が #{TIMEOUT.total_seconds.to_i} 秒で終わらなかったため止める" }
            LibC.TerminateProcess(info.hProcess, 1_u32)
            LibC.WaitForSingleObject(info.hProcess, TERMINATE_WAIT_MS)
            return nil
          end

          code = 0_u32
          return nil if LibC.GetExitCodeProcess(info.hProcess, pointerof(code)) == 0
          code.to_i32!
        ensure
          LibC.CloseHandle(info.hThread)
          LibC.CloseHandle(info.hProcess)
        end
      {% else %}
        nil.as(Int32?)
      {% end %}
    end

    # 引数を 1 つとして渡るように括る。
    #
    # Windows のパスは " を含められないので、" の逃がしは要らない。
    # 末尾の \ だけは落とす。閉じる " の直前にあると、" を逃がす印として読まれる。
    def self.quote(part : String) : String
      %("#{part.rstrip('\\')}")
    end
  end
end
