require "log"

require "./config/models"
require "./config/repository"
require "./config/usecase"
require "./error/usecase"
require "./runtime/i18n"
require "./runtime/logging"
require "./runtime/paths"
require "./runtime/scheduler"
require "./runtime/tray"
require "./runtime/win32"
require "./steamvr/openvr_repository"
require "./steamvr/repository"
require "./steamvr/usecase"

# composition root。
# 設定の解決、アダプタの選択、usecase への依存注入をここで一度だけ行う。
module KxSleepKeeper
  # リリースのワークフローが、タグから決めた値を KXSLEEPKEEPER_VERSION で渡す。
  # 手元のビルドでは渡らないため、リリース版と見分けが付く既定値を使う。
  VERSION = {{ (env("KXSLEEPKEEPER_VERSION") || "") == "" ? "0.1.0-dev" : env("KXSLEEPKEEPER_VERSION") }}

  Log = ::Log.for("main")

  class Application
    # 多重起動の抑止に使う名前付きミューテックス。
    SINGLE_INSTANCE_NAME = "Local\\KxSleepKeeper"

    def initialize
      # ログを最初に立てる。
      # 配布物はコンソールを持たないため、ここから下で落ちたものは
      # ファイルへ書けなければどこにも残らない。
      # 読み込んだ設定のレベルへは load_config が改めて差し替える。
      @log_backend = Runtime::DailyFileBackend.new(Runtime::Paths.log_directory)
      Runtime::Logging.setup(@log_backend)

      @errors = Error::Usecase.new
      @tray = Runtime::Tray.new
      @config = ::Config::Usecase.new(::Config::FileRepository.new(Runtime::Paths.config_path))

      @openvr = SteamVR::OpenVRRepository.new
      @steamvr = SteamVR::Usecase.new(
        @openvr,
        SteamVR::FileManifestStore.new,
        Runtime::Paths.manifest_path,
        Runtime::Paths.executable_path,
      )
      # SteamVR の同期が必要だったのに終わっていないか。再試行の判断に使う。
      @steamvr_sync_pending = false
      # 設定へ書けなかった SteamVR の記録。書ける機会に書き直すために持つ。
      @steamvr_record_pending = nil.as({Bool, String}?)
      @scheduler = Runtime::Scheduler.new(@steamvr, @errors)
      @stopping = false
    end

    def run : Nil
      # 手動起動と SteamVR の自動起動が重なると、2 つのプロセスが同じ設定ファイルへ書き、
      # 同じ操作を SteamVR へ二重に行うことになる。
      # 後から起動したほうは何もせず終了する。
      unless single_instance?
        Log.info { "KxSleepKeeper は既に起動している。このプロセスは終了する" }
        return
      end

      Log.info { "KxSleepKeeper #{VERSION} を起動する" }

      # トレイを先に立てる。
      # 設定の検証エラーなど、設定の読み込みの途中で利用者へ伝えたいことがあるためである。
      #
      # 立てられなければ起動を終える。
      # トレイは終了を選べる唯一の操作面であり、無いまま常駐すると
      # 終了できないプロセスが、多重起動の抑止によって置き換えもできずに残る。
      unless start_tray
        Log.error { "トレイを作れなかった。操作する手立てが無いため起動を終える" }
        return
      end
      load_config
      start_steamvr
      Log.info { "常駐へ入った" }
      main_loop
    ensure
      shutdown
    end

    private def single_instance? : Bool
      {% if flag?(:windows) %}
        Runtime::Win32.acquire_single_instance(SINGLE_INSTANCE_NAME)
      {% else %}
        true
      {% end %}
    end

    private def load_config : Nil
      errors = @config.load

      # UI の言語は起動時に一度だけ決める。
      # 設定を読めなかった場合は既定値の "auto" が使われ、OS の表示言語に従う。
      Runtime::I18n.locale = Runtime::I18n.resolve(@config.current.language)

      unless errors.empty?
        Log.error { "設定の検証エラー: #{errors.join(" / ")}" }
        # 読めなかった設定は既定値で置き換わる。
        # 黙って始めると、設定したつもりの値が使われていないことへ利用者が気付けない。
        @errors.notify(Runtime::I18n.t("notify.config_invalid.title"), errors.map(&.to_s).join("\n"))
      end
      @config.on_apply = ->(root : ::Config::Root) { apply(root) }
      apply(@config.current)
    end

    # 設定スナップショットを各所へ配る。
    # 機能を足したら、その usecase への差し替えをここへ並べる。
    private def apply(root : ::Config::Root) : Nil
      Runtime::Logging.setup(@log_backend, root.log_level)
    end

    private def start_tray : Bool
      @tray.on_command = ->(command : Runtime::Tray::Command) { handle(command) }
      @tray.start
      @errors.notifier = ->(title : String, body : String) { @tray.show_balloon(title, body) }
      @errors.log_text = ->(key : String) { Runtime::I18n.log_text(key) }
      @errors.display_text = ->(key : String) { Runtime::I18n.t(key) }
      true
    rescue exception
      # notifier をまだ登録していないため、ここで伝えられるのはログだけである。
      Log.error(exception: exception) { "トレイの初期化" }
      false
    end

    # SteamVR が起動していない状態で手動起動された場合も常駐を続け、scheduler が再試行する。
    private def start_steamvr : Nil
      @errors.guard("error.steamvr_start") do
        if @openvr.open
          register_steamvr unless @config.current.steamvr.auto_launch_configured
          sync_steamvr
        end
        update_tray_state
      end
    end

    private def sync_steamvr : Nil
      # 印は呼ぶ前に立てる。
      # 同期の途中で例外が出ると外側の guard が握り、この先の行に届かない。
      # 印が下りたままだと、設定に残る過去の決着によって再試行の条件も外れ、
      # 移動した実行ファイルのパスが次の起動まで直らない。
      @steamvr_sync_pending = true

      result = @steamvr.sync(@config.current.steamvr)
      @steamvr_sync_pending = result.outcome.failed?

      section = result.section
      return unless section
      record_steamvr(section.auto_launch_registered, section.last_exe_path)
    end

    private def register_steamvr : Nil
      @errors.guard("error.steamvr_register") do
        next unless @steamvr.register
        record_steamvr(true, Runtime::Paths.executable_path)
        update_tray_state
      end
    end

    private def unregister_steamvr : Nil
      @errors.guard("error.steamvr_unregister") do
        result = @steamvr.unregister
        next if result.failed?

        # 自動起動を無効にできた時点で設定へ書き戻す。
        # マニフェストの登録解除だけが失敗した場合に「登録済み」を残すと、
        # 次回起動時の同期が自動起動を有効に戻してしまう。
        record_steamvr(false, "")
        update_tray_state

        if result.auto_launch_only?
          @errors.notify(
            Runtime::I18n.t("notify.steamvr_unregister_partial.title"),
            Runtime::I18n.t("notify.steamvr_unregister_partial.body"),
          )
        end
      end
    end

    # SteamVR の決着を設定へ書き戻す。
    #
    # 書けなかった場合は内容を覚えておき、後で書き直す。
    # 記録そのものは record が動作へ反映しているため、
    # 常駐している間は保留のままでも表示や再試行の判断は正しい。
    # 落とすと次回の起動でディスク側の古い決着を読むことになり、
    # 登録を解除した直後であれば、同期がそれを登録の消失と読んで有効に戻す。
    #
    # 自動起動の決着（auto_launch_configured）は、この経路ではつねに真である。
    # 登録も解除も同期も、SteamVR 側の操作が済んだ後にだけここへ来る。
    private def record_steamvr(registered : Bool, exe_path : String) : Nil
      if @config.record(&.with_steamvr(registered, exe_path))
        @steamvr_record_pending = nil
        return
      end

      # 見送った理由は record が記録する。
      @steamvr_record_pending = {registered, exe_path}
    end

    # 書けなかった記録を書き直す。
    #
    # SteamVR 側の操作はやり直さない。登録も解除も済んでおり、
    # 残っているのは決着を設定へ残すことだけである。
    # 書けなかった原因は外部の編集や一時的な書き込みの失敗であり、
    # 利用者が直したり、編集が終わったりすれば次の機会に書ける。
    private def retry_records : Nil
      if pending = @steamvr_record_pending
        record_steamvr(pending[0], pending[1])
      end
    end

    private def handle(command : Runtime::Tray::Command) : Nil
      case command
      in .open_config_file?
        open_with_shell(@config.repository.path)
      in .reload_config?
        reload_config
      in .register_steam_vr?
        register_steamvr
      in .unregister_steam_vr?
        unregister_steamvr
      in .open_log_directory?
        open_with_shell(Runtime::Paths.log_directory)
      in .quit?
        @stopping = true
      end
    rescue exception
      @errors.handle("error.tray_action", exception)
    end

    private def reload_config : Nil
      errors = @config.reload
      if errors.empty?
        @errors.notify(
          Runtime::I18n.t("notify.config_reloaded.title"),
          Runtime::I18n.t("notify.config_reloaded.body"),
        )
      else
        @errors.notify(Runtime::I18n.t("notify.config_invalid.title"), errors.map(&.to_s).join("\n"))
      end
    end

    private def open_with_shell(target : String) : Nil
      {% if flag?(:windows) %}
        Runtime::Win32.open_with_shell(target)
      {% else %}
        Log.info { "開く対象: #{target}" }
      {% end %}
    end

    private def update_tray_state : Nil
      @tray.steamvr_available = @openvr.opened?
      @tray.steamvr_registered = @steamvr.registered?
    end

    # 常駐の主ループ。
    #
    # トレイのメッセージポンプとポーリングを 1 本のスレッドで回す。
    # sleep を挟むことで、他のファイバへ実行が渡る。
    private def main_loop : Nil
      # トレイメニューを開いている間、TrackPopupMenu は選択かキャンセルまで戻らない。
      # その間も SteamVR の終了イベントの確認を進めるため、
      # トレイのタイマーからも 1 拍分を回す。
      @tray.on_idle = -> { background_step }

      until @stopping
        @errors.guard("error.tray_pump") { @tray.pump }
        break if @stopping
        break if @tray.quit_requested?

        background_step
        break if @scheduler.quit_requested?

        sleep 10.milliseconds
      end
    end

    # 主ループ 1 拍のうち、トレイのメッセージ処理以外。
    # 主ループからも、トレイメニュー表示中のタイマーからも呼ぶ。
    private def background_step : Nil
      retry_steamvr if steamvr_retry_needed?
      retry_records if @scheduler.retry_record?
      @scheduler.step
      # メニューを出している最中に SteamVR が終了した場合、主ループは TrackPopupMenu の中で
      # 止まっており、終了の判定まで戻れない。メニューを閉じて戻す。
      @tray.close_menu if @scheduler.quit_requested?
      # 他のファイバへ実行を渡す。
      Fiber.yield
    end

    # OpenVR につながっていないか、自動登録の決着がついていない間は試し直す。
    #
    # 接続だけを見るわけにはいかない。
    # 初期化に成功しても登録が一時的に失敗することはあり、そのまま諦めると
    # 一度も登録しないまま SteamVR の終了に合わせて終わってしまうためである。
    #
    # 同期の失敗も同じである。設定には過去の決着が残っているため、
    # そこだけを見ると、移動した実行ファイルのパスが次の起動まで直らない。
    private def steamvr_retry_needed? : Bool
      return true unless @openvr.opened?
      return true if @steamvr_sync_pending
      !@config.current.steamvr.auto_launch_configured
    end

    # SteamVR を後から起動した場合に備え、初期化を一定間隔でやり直す。
    private def retry_steamvr : Nil
      return unless @scheduler.retry_openvr?
      start_steamvr
    end

    # 書けていない記録を終了の前に書き切る。
    #
    # 周期の書き直しは 60 秒ごとであり、その間に終了されると記録はメモリごと消える。
    # 登録を解除した記録であれば、次の起動でディスク側の古い「登録済み」を読んだ
    # 同期が自動起動を有効に戻す。
    #
    # 例外は握る。終了の途中であり、ここで抜けると残りの後始末が走らない。
    private def flush_records : Nil
      retry_records
    rescue exception
      Log.error(exception: exception) { "終了時の記録の書き戻しに失敗した" }
    end

    # アダプタの生存期間は composition root が持つ。
    private def shutdown : Nil
      Log.info { "KxSleepKeeper を終了する" }
      flush_records
      @tray.stop rescue nil
      @openvr.close rescue nil
    end
  end
end

# 漏れた例外をログへ残してから終える。
#
# 配布物は /SUBSYSTEM:WINDOWS でリンクしており、コンソールを持たない。
# 標準出力と標準エラーは閉じたハンドルになるため、ここで漏れた例外はどこにも出ない。
# 囲わないと「起動したのに何も起こらない」だけが残り、原因を追う手掛かりが無くなる。
#
# ログの設定は Application の生成が最初に行う。生成の途中で落ちたものも残すためである。
begin
  KxSleepKeeper::Application.new.run
rescue exception
  # ログの設定より前で落ちた場合は、既定のバックエンドが閉じた標準エラーへ書こうとして
  # ここでも失敗する。そこまでは面倒を見ず、終了コードだけ残して終える。
  KxSleepKeeper::Log.fatal(exception: exception) { "起動を続けられないため終了する" } rescue nil
  exit 1
end
