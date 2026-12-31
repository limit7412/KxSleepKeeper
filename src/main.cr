require "log"

require "./anchor/openvr_directory"
require "./anchor/pipe_link"
require "./anchor/usecase"
require "./config/models"
require "./config/repository"
require "./config/usecase"
require "./dashboard/guide"
require "./dashboard/presenter"
require "./dashboard/settings"
require "./dashboard/usecase"
require "./driver/resource_bundle"
require "./driver/usecase"
require "./driver/vrpath_registry"
require "./error/usecase"
require "./height/openvr_repository"
require "./height/usecase"
require "./input/openvr_repository"
require "./input/usecase"
require "./marker/openvr_repository"
require "./marker/usecase"
require "./dashboard/aim"
require "./oyasumivr/models"
require "./oyasumivr/repository"
require "./runtime/i18n"
require "./runtime/logging"
require "./runtime/paths"
require "./runtime/scheduler"
require "./runtime/tray"
require "./runtime/win32"
require "./steamvr/openvr_repository"
require "./steamvr/repository"
require "./steamvr/usecase"
require "./update/installer"
require "./update/models"
require "./update/repository"
require "./update/usecase"
require "./xsoverlay/repository"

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

    # 置き換えて起動したプロセスが常駐へ入ったことを伝える名前付きイベント。
    READY_EVENT_NAME = "Local\\KxSleepKeeper.Ready"

    # その知らせを待つ期限。
    #
    # 通常は 1 秒かからずに解ける。長く取ってあるのは、置き換えた直後の exe が
    # 初回の実行であり、Defender の検査がそこへ乗るためである。
    #
    # 短すぎても壊れはしない。期限が来たら抑止を取り直しにいき、
    # 子が握っていれば取れず、こちらが引く。判断はミューテックスに任せてある。
    READY_TIMEOUT = 20.seconds

    # 知らせが来たかを見に行く間隔。
    READY_POLL = 100.milliseconds

    # リリースページとして開いてよい URL の先頭。
    #
    # 開く URL は GitHub API の応答から来る。シェルへ渡す前に、
    # このリポジトリのリリースページであることを確かめる。
    RELEASE_PAGE_PREFIX = "https://github.com/limit7412/KxSleepKeeper/releases/"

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
      # 設定を書く役目を別のプロセスへ渡したか。
      # 渡した後は書かない。同じ一時ファイルを 2 つのプロセスが使うことになる。
      @config_handed_over = false
      # 置き換えに失敗して実行ファイルが正規のパスに無いか。
      # 復旧は利用者が手で行うため、常駐している間は下がらない。
      @update_broken = false
      # その旨を知らせ済みか。起動時に起きた場合は言語がまだ決まっていないので、後で知らせ直す。
      @update_broken_notified = false

      # User-Agent の無い要求を GitHub API は拒む。実行中の版が分かる形にしておく。
      # 確認と取得は同じ境界を使う。相手は同じ GitHub である。
      update_repository = Update::GitHubRepository.new("KxSleepKeeper/#{VERSION}")
      @update = Update::Usecase.new(update_repository)
      # 確認が走っている間か。押し直しや周期の重なりで多重に投げないために持つ。
      @update_checking = false
      # 確認の最中に来た要求。終わってから改めて確認するために覚える。
      @update_recheck = false
      @update_recheck_manual = false
      # 直近の確認の結末（抑止前）。
      # 保留していた手動の要求へ、確認を投げ直さずに応えるために持つ。
      @update_last_result = nil.as(Update::CheckResult?)
      # 直近の確認でバルーンを出せたか。押した側への応答が済んでいるかの判断に使う。
      @update_last_notified = false
      # 知らせた版を設定へ書けていないか。書けた機会に書き直すために持つ。
      @update_record_pending = false
      # 取得と置き換え。
      @installer = Update::Installer.new(
        update_repository,
        VERSION,
        Runtime::Paths.executable_path,
        Runtime::Paths.staged_executable_path,
        Runtime::Paths.previous_executable_path,
      )
      # 取得が走っている間か。押し直しで二重に取りに行かないために持つ。
      @update_downloading = false
      # 取得して検証まで済んだ版のタグ。表示と適用の判断に使う。
      @update_staged_tag = nil.as(String?)
      # 覚えてある結末がどのチャンネルのものか。今の設定と突き合わせるために持つ。
      @update_last_channel = nil.as(String?)
      # 今のチャンネルの確認が最後に終わった時刻。ダッシュボードの更新のページへ出す。
      @update_checked_at = nil.as(Time?)
      # ダウンロードや適用の結末。ダッシュボードの更新のページの 1 行へ出す。
      @update_notice = ""
      @height = Height::Usecase.new(Height::OpenVRRepository.new(@openvr))
      # 睡眠中かを読む先。使うかどうかは apply で設定から決める。
      @oyasumivr = OyasumiVR::Repository.new(OyasumiVR::NetworkClient.new)
      # 連携を使っている間は、睡眠モードのときだけ高さを自動で戻す。
      # 見つけていない間と読めていない間は戻さない。起きているのに戻すほうが害が大きい。
      @height.sleeping = -> { !@oyasumivr.enabled? || @oyasumivr.state.asleep? }
      # 直近に見た連携の状態。変わったときだけログへ書くために持つ。
      @oyasumivr_status = OyasumiVR::Status::Disabled
      # HMD の中へ出す通知の送り先。トレイのバルーンは HMD を被っている間は見えない。
      @xsoverlay = XSOverlay::WebsocketRepository.new
      @height.on_record = ->(record : Height::Record) { notify_record(record) }
      # SteamVR のダッシュボードのタブ。設定で無効にしている間と、例外で止めた後は nil である。
      @dashboard = nil.as(Dashboard::Usecase?)
      # タブの描画先。作るのは 1 回だけで、以後は使い回す。
      @dashboard_canvas = nil.as(Dashboard::Canvas?)
      # タブで押された操作。画面の 1 拍を抜けてから行うために溜める。
      @dashboard_actions = [] of String
      # タブの設定のページで押された行と打たれた文字。同じく、画面の 1 拍を抜けてから行う。
      # 保存は設定を配り直し、タブを消す設定ならタブそのものを止める。画面の 1 拍の中では行えない。
      @dashboard_events = [] of Proc(Nil)
      # 高さの手動の操作の直近の結末。タブのボタンの下へ出す。
      @height_notice = ""
      # 例外でタブを止めたか。止めた後は、設定を読み直しても作り直さない。
      @dashboard_failed = false
      # 足の向きの固定。姿勢を書き換えるのは SteamVR に入れたドライバで、ここは指示を出す。
      @anchor = Anchor::Usecase.new(Anchor::PipeLink.new, Anchor::OpenVRDirectory.new(@openvr))
      # 睡眠モードを読めていない間は固定しない。寝ていないのに体の向きが固まるほうが害が大きい。
      @anchor.sleeping = -> { @oyasumivr.enabled? && @oyasumivr.state.asleep? }
      @anchor.on_event = ->(event : Anchor::Event) { on_anchor_event(event) }
      # 足の向きの固定に使うドライバの導入と取り外し。ドライバのファイルは実行ファイルに埋めてある。
      @driver = Driver::Usecase.new(
        Driver::ResourceBundle.new,
        Driver::VrpathRegistry.new(Driver::VrpathRegistry.default_config_path),
        Runtime::Paths.driver_directory,
        VERSION,
      )
      # 直近に読んだドライバの登録の様子と、読んだ時刻。画面の描き直しのたびに設定ファイルを読まないために持つ。
      @driver_status = nil.as({Driver::Status, Time::Instant}?)
      # ドライバの導入と取り外しの直近の結末。ドライバのページへ出す。
      @driver_notice = ""
      input = Input::OpenVRRepository.new(@openvr)
      @long_press = Input::LongPress.new(input)
      @haptics = Input::Haptics.new(input)
      # ダッシュボードを閉じた VR 空間で、コントローラーを向けて足の固定方向を決める操作。
      @steer = Input::Steer.new(input)
      @marker = Marker::Usecase.new(Marker::OpenVRRepository.new(@openvr))
      # 矢印を出す長さ。0 なら出さない。
      @marker_duration = Time::Span.zero
      # ダッシュボードで足の固定方向を決めている間の、まだ保存していない向き。
      @aim = Dashboard::Aim.new(
        -> { @config.current.anchor.direction_deg },
        -> { @anchor.body },
      )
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
      # 置き換えたときに残る古い実行ファイルは、次の起動、つまりここで消す。
      @installer.discard_previous
      # 取得の途中で終了した場合、片方だけが残る。ここで片付ける。
      @installer.discard_incomplete
      load_config

      # 取得しておいた更新があれば、ここで置き換えて新しい exe へ渡す。
      #
      # 多重起動の抑止より後に置く。既に常駐しているプロセスがある状態で置き換えると、
      # 起動した新しい側が抑止に当たって即座に終わり、置き換えだけが済んだ形になる。
      # 抑止を通ってから、ミューテックスを手放して渡す。
      #
      # 設定を読んだ後に置く。取得しておいたものが今のチャンネルの対象かを見るためである。
      # 取得と置き換えの間には、設定を変えて再起動するだけの間がある。
      # トレイと設定を持っていても退避の妨げにはならない。どちらもファイルを開いたままにしない。
      return if hand_over_to_staged.finished?

      # 置き換えに失敗して実行ファイルが無いままなら、ここで知らせる。
      notify_update_broken
      start_steamvr
      refresh_driver
      # ここまで来れば常駐へ入る。置き換えて起動された場合、渡した側がこれを待っている。
      signal_ready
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

    # 置き換えのために手放した抑止を取り直す。
    # 手放した後で新しい exe を起動できなかった場合に呼ぶ。
    # 取り直せたかを返す。取れなければ別のプロセスが常駐に入っている。
    private def reacquire_single_instance : Bool
      {% if flag?(:windows) %}
        Runtime::Win32.acquire_single_instance(SINGLE_INSTANCE_NAME)
      {% else %}
        true
      {% end %}
    end

    # 置き換えのために抑止を手放す。
    private def release_single_instance : Nil
      {% if flag?(:windows) %}
        Runtime::Win32.release_single_instance
      {% end %}
    end

    # 常駐へ入ったことを、置き換えて起動した側へ伝える。
    #
    # 呼ぶのは run の最後の 1 か所だけとする。
    # ここより手前には抑止に掛かる、トレイを作れない、また置き換えへ入るという
    # 引き返す経路があり、そのどれかで終わるプロセスに「常駐へ入った」と言わせるわけにはいかない。
    private def signal_ready : Nil
      {% if flag?(:windows) %}
        Runtime::Win32.signal_ready(READY_EVENT_NAME)
      {% end %}
      Log.info { "常駐へ入った" }
    end

    private def load_config : Nil
      errors = @config.load

      # UI の言語は起動時に一度だけ決める。
      # 設定を読めなかった場合は既定値の "auto" が使われ、OS の表示言語に従う。
      Runtime::I18n.locale = Runtime::I18n.resolve(@config.current.language)

      # 知らせ済みの版を復元してから最初の確認を行う。
      # 先に確認すると、前回知らせた版をもう一度知らせてしまう。
      @update.notified_tag = @config.current.update.notified_version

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
      @height.settings = height_settings(root.height)
      @oyasumivr.configure(root.sleep.oyasumivr.enabled, root.sleep.oyasumivr.poll_interval_s.seconds)
      @anchor.settings = anchor_settings(root.anchor)
      @marker_duration = root.anchor.marker_seconds.seconds
      @long_press.settings = long_press_settings(root.input.long_press)
      @steer.button = Input::Steer.button_for(@long_press.settings)
      @haptics.enabled = root.input.long_press.haptics
      sync_dashboard(root)
      @xsoverlay.configure(root.xsoverlay.enabled, root.xsoverlay.port)
      # 起動時の 1 回目の確認はここで走る。チャンネルを変えたときも確かめ直す。
      # 直前の結果は別のチャンネルのものであり、次の確認までメニューに残すわけにはいかない。
      check_update unless @update.checked?(root.update.channel)
    end

    # 設定の文字列と秒数を、高さの保護が使う型へ直す。
    # 値は検証を通っている。知らない動かし方が来た場合は、書き込まないほうへ倒す。
    private def height_settings(section : ::Config::HeightSection) : Height::Settings
      Height::Settings.new(
        Height::Mode.parse?(section.mode) || Height::Mode::Observe,
        section.settle_seconds.seconds,
        section.min_correction_m,
        section.max_correction_m,
      )
    end

    # 値は検証を通っている。知らない方式が来た場合は、元の推定を残すほうへ倒す。
    private def anchor_settings(section : ::Config::AnchorSection) : Anchor::Settings
      Anchor::Settings.new(
        section.enabled,
        section.mode == "freeze" ? Anchor::Mode::Freeze : Anchor::Mode::Direction,
        section.follow_sleep,
        section.tracking_system,
        auto_lie: section.auto_lie,
        # 設定は度で持ち、固定の制御はラジアンで扱う。
        direction: section.direction_deg.try { |degrees| degrees * Math::PI / 180.0 },
        lie_after: section.lie_seconds.seconds,
      )
    end

    # 知らないボタンや手が来た場合は、長押しを読まない。意図しないボタンで切り替わるよりよい。
    private def long_press_settings(section : ::Config::LongPressSection) : Input::Settings
      button = Input::BUTTONS[section.button]?
      hands = Input::Hands.parse?(section.hands)
      Input::Settings.new(
        section.enabled && !button.nil? && !hands.nil?,
        button || 0,
        hands || Input::Hands::Both,
        section.hold_seconds.seconds,
        section.haptics,
      )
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

    # 更新の確認。
    #
    # HTTP の応答待ちは別のファイバで行う。
    # 主ループの中で待つと、その間はトレイの操作も SteamVR の終了の確認も止まる。
    # ファイバは主ループの Fiber.yield で進むため、待っている間も常駐は動き続ける。
    #
    # 手動の確認は check_enabled を無視する。
    # 自動の確認を切っている利用者でも、押したときは確かめたいはずである。
    #
    # 逆に、切っている間はチャンネルを変えても確かめ直さない。
    # 「こちらから見に行かない」という指定であり、選択を変えたことは
    # それ自体では確認の要求ではないためである。
    private def check_update(manual : Bool = false) : Nil
      return unless manual || @config.current.update.check_enabled

      # 確認の最中に来た要求は捨てずに保留する。
      # チャンネルを変えた直後がこれにあたり、捨てると新しいチャンネルは
      # 次の 24 時間の周期まで未確認のままになる。
      if @update_checking
        @update_recheck = true
        @update_recheck_manual ||= manual
        return
      end

      @update_checking = true
      channel = @config.current.update.channel
      spawn do
        begin
          # 抑止前の結末を覚える。保留していた手動の要求へはこちらを返す。
          # 自動のために UpToDate へ倒した結末を返すと、トレイメニューに新しい版が
          # 出ているのにバルーンだけ「最新である」と言うことになる。
          result = @update.check(VERSION, channel)

          if channel == @config.current.update.channel
            @update_last_channel = channel
            @update_last_result = result
            # 比べられない版では確認そのものを行っていないので、時刻を残さない。
            @update_checked_at = Time.local unless result.outcome.unknown?
            @update_last_notified =
              notify_update(manual ? result : @update.suppress_notified(result), manual)
          else
            # 覚えてある結末は今のチャンネルのものではなくなった。
            # 保留した要求へこれを返すわけにはいかない。
            @update_last_channel = nil
            @update_checked_at = nil
            # 確認の最中にチャンネルが変わっていた。この結果は今の設定のものではない。
            # stable を選び直した利用者へプレリリースのバルーンを出すわけにはいかない。
            #
            # 捨てるだけでは足りない。check は checked_channel を旧チャンネルへ
            # 書き換えており、今のチャンネルは未確認の扱いに変わっている。
            # 予約しないと、次の 24 時間の周期まで戻らない。
            @update_recheck = true
            @update_recheck_manual ||= manual
          end
        rescue exception
          @errors.handle("error.update_check", exception)
        ensure
          @update_checking = false
          # 見つけた版はトレイの項目を変える。確認はファイバで進むため、
          # ここで写し直さないと、次に何かが状態を触るまで「更新をダウンロード」が出ない。
          update_tray_state
          flush_pending_update_check
        end
      end
    end

    # 確認の最中に来ていた要求をここで片付ける。
    private def flush_pending_update_check : Nil
      return unless @update_recheck

      @update_recheck = false
      manual = @update_recheck_manual
      @update_recheck_manual = false

      # 走っていた確認が今のチャンネルのものだったかで判断する。
      # Usecase#checked? では判断できない。あれは「これまでに確認できたか」であり、
      # 今しがた走った確認とは別のことを言う。
      # 失敗した確認は checked_channel を書き換えないため、チャンネルを変えて戻した後に
      # 失敗が返ると、古い確認の checked? が真のまま残って取り直しを飛ばしてしまう。
      unless @update_last_channel == @config.current.update.channel
        check_update(manual: manual)
        return
      end

      # 今のチャンネルの確認が終わっている。保留していたのは手動の要求だけなので、
      # 同じ確認をもう一度投げずに、終わった結果をそのまま知らせる。
      return unless manual

      # 待っている間にバルーンが出ていれば、押した側への応答は済んでいる。
      # 結末が Available かどうかでは判断できない。
      # 既に知らせた版は自動の側で抑止され、バルーンが出ないまま Available で残る。
      return if @update_last_notified

      result = @update_last_result
      return unless result

      @update_last_notified = notify_update(result, manual: true)
    end

    # 自動の確認は、新しい版が出ていたときだけ知らせる。
    # 手動で押したときは結末をそのまま返す。黙ると無反応と区別が付かないためである。
    #
    # バルーンを出せたかどうかを返す。
    # 保留していた手動の要求へ応答が済んでいるかの判断に使う。
    private def notify_update(result : Update::CheckResult, manual : Bool) : Bool
      case result.outcome
      in .available?
        release = result.release
        return false unless release
        # 取得できるかどうかで案内を分ける。
        # アセットが無いか digest が付いていないリリースでは取得の項目を出さないため、
        # 「取得できる」と書くと、押す先の無い案内になる。
        body = release.asset ? "notify.update_available.body" : "notify.update_available.body_release_page"
        shown = @errors.notify(
          Runtime::I18n.t("notify.update_available.title"),
          Runtime::I18n.t(body, {"version" => release.tag}),
        )
        # 出せたときだけ覚える。
        # 出ていない版を覚えると、利用者が一度も見ないまま以後の確認で抑止される。
        # 自動と手動のどちらの経路でも、覚えるのはここだけである。
        return false unless shown
        @update.mark_notified(release)
        remember_notified_update
        true
      in .up_to_date?
        return false unless manual
        @errors.notify(
          Runtime::I18n.t("notify.update_none.title"),
          Runtime::I18n.t("notify.update_none.body"),
        )
      in .unreachable?
        return false unless manual
        @errors.notify(
          Runtime::I18n.t("notify.update_failed.title"),
          Runtime::I18n.t("notify.update_failed.body"),
        )
      in .incomplete?
        # 自動の確認は黙る。押されたときだけ、言い切れないことを返す。
        return false unless manual
        @errors.notify(
          Runtime::I18n.t("notify.update_unsure.title"),
          Runtime::I18n.t("notify.update_unsure.body"),
        )
      in .unknown?
        # 手元ビルドでは比べる相手が無い。押しても何も言わない。
        Log.info { "実行中の版を比べられないため確認しない: #{VERSION}" }
        false
      end
    end

    # 知らせた版を設定へ残す。
    # 本体は SteamVR の自動起動で立ち上がるため、覚えておかないと
    # VR を始めるたびに同じ更新のバルーンが出る。
    #
    # 書けなかった場合は覚えておき、後で書き直す。
    # 知らせたことはメモリ上では記録済みであり、以後の確認は抑止される。
    # ここで諦めると、利用者が設定を直しても書かれないまま次の起動を迎える。
    private def remember_notified_update : Nil
      tag = @update.notified_tag
      if tag.empty?
        @update_record_pending = false
        return
      end

      # 設定を書く役目を渡した後は書かない。常駐している側と重なる。
      #
      # ただし保留には残す。知らせたことはメモリ上で記録済みであり、
      # ここで落とすと、渡しに失敗して常駐を続けた場合に以後の確認が抑止され、
      # ディスクへも残らないまま次の起動で同じ版をまた知らせることになる。
      if @config_handed_over
        @update_record_pending = true
        return
      end

      # 見送った理由は record が記録する。
      @update_record_pending = !@config.record(&.with_update_notified(tag))
    end

    # 引き渡しの結末。
    #
    # 真偽で返していたが、それでは 3 つの失敗が同じ「偽」に潰れる。
    # 置き換えは済んでいるのに「取得し直す」と案内したり、
    # 復旧の案内を出した直後に、無効化した操作を勧めたりすることになる。
    enum HandOver
      # 取得しておいたものが無く、何もしなかった。
      None
      # 置き換えて新しい実行ファイルへ渡した。呼び出し側は終わる。
      Handed
      # 置き換えは済んだが起動できなかった。次の起動から新しい版になる。
      Replaced
      # 置き換えに失敗した。取得しておいたものは捨ててある。取り直せる。
      Failed
      # 退避を戻せなかった。実行ファイルが正規のパスに無い。
      Broken
      # 書き切れていない記録があるため見送った。取得しておいたものは残っている。
      Postponed
      # 抑止を取り直せず、別のプロセスが常駐に入った。このプロセスは終わる。
      Superseded

      # このプロセスが常駐へ進まず終わるべきか。
      def finished? : Bool
        handed? || superseded?
      end
    end

    # 取得しておいた更新を置き換えて、新しい実行ファイルへ渡す。
    #
    # 結末を返す。呼び出し側は自分の終わり方と、利用者への伝え方を決める。
    # 起動時は常駐に入らずそのまま終わり、常駐中は主ループを抜ける。
    #
    # ミューテックスは置き換えが済んでから手放す。
    # 握ったまま起動すると、新しい側が「既に起動している」と判断して終わってしまう。
    # 一方、置き換えの前に手放すと、置き換えに失敗したときに抑止だけが解けた状態が残る。
    private def hand_over_to_staged : HandOver
      staged = @installer.staged(@config.current.update.channel)
      return HandOver::None unless staged

      # 保留している記録は、置き換えより前に書き切る。
      #
      # 渡した後は、子が起動の途中で SteamVR の同期から設定を書き始める。
      # こちらの終了処理にも flush_records があり、そちらと重なると、
      # 同じ config.json.tmp を 2 つのプロセスが使うことになる。
      # 書きかけが混ざったものがそのまま設定として置かれる。
      retry_records

      # 書き切れなかった記録を抱えたまま渡さない。
      #
      # 渡した後はこちらが書かないため、その記録は失われる。
      # 登録解除の記録であれば、子はディスクの古い「登録済み」を読んで自動起動を戻す。
      #
      # 判定は置き換えより前に行う。後に置くと、実行ファイルは入れ替わり
      # 取得しておいたものも消えた後で「適用しなかった」と伝えることになる。
      if records_pending?
        Log.error { "保留している記録を書き切れないため置き換えを見送る" }
        return HandOver::Postponed
      end

      return HandOver::Failed unless @installer.apply(staged)

      # ここから先は設定を書かない。
      #
      # 待ちの間も、このプロセスのファイバは進む。起動時の更新の確認がこれにあたり、
      # 新しい版を見つけて知らせると、知らせた版の記録を設定へ書きに行く。
      # 子はその頃には起動して SteamVR の同期から設定を書き始めており、
      # 同じ config.json.tmp を 2 つのプロセスが使うことになる。
      @config_handed_over = true

      release_single_instance
      launch = launch_replacement
      if launch.ready?
        Log.info { "置き換えた実行ファイルへ渡した: #{staged.tag}" }
        return HandOver::Handed
      end

      # 渡し切れなかった。置き換えそのものは済んでいるので、
      # 次に起動されるのは新しい実行ファイルである。壊れた状態は残らない。
      # 抑止だけが解けたまま常駐を続けるわけにはいかないので取り直す。
      #
      # 取り直せるかどうかで、子がどうなったかも決まる。
      # 子は起動して最初に抑止を取るため、生きているなら取り直せない。
      # 期限までに知らせてこなかった子については、ここが唯一の判断材料になる。
      #
      # 取り直せなければ、手放した隙に別のプロセスが常駐へ入っている。
      # そのまま続けると、同じ操作を 2 つのプロセスが SteamVR へ行うことになる。
      # 抑止そのものが避けようとしている状態であり、こちらが引く。
      unless reacquire_single_instance
        # 常駐は別のプロセスのものになった。設定を書く役目もそちらへ渡ったままにする。
        if launch.unconfirmed?
          Log.error { "置き換えた実行ファイルは生きているが、常駐へ入ったと知らせてこない。こちらは終わる" }
        else
          Log.error { "抑止を取り直せなかった。別のプロセスが常駐しているため、こちらは終わる" }
        end
        return HandOver::Superseded
      end

      # 常駐を続ける。子は抑止を握っていないので、設定を書く役目も戻る。
      @config_handed_over = false
      Log.error { "置き換えた実行ファイルへ渡せなかった。次の起動から新しい版になる" }
      HandOver::Replaced
    rescue exception : Update::Installer::RollbackFailed
      # 正規のパスに実行ファイルが無い。取得しておいたものは捨てない。
      # 捨てると復旧の材料が .old だけになり、そちらも戻せなかったからここへ来ている。
      # 常駐はメモリ上で続くが、次の起動には実行ファイルが要る。利用者へ伝える。
      Log.error(exception: exception) { "置き換えに失敗し、退避した実行ファイルも戻せなかった" }
      @update_broken = true
      notify_update_broken
      HandOver::Broken
    rescue exception
      # 置き換えに失敗しても常駐は続ける。
      # 退避したものは Installer が戻しており、実行ファイルは元のままである。
      # 取得しておいたものは捨てる。同じものでまた失敗するだけである。
      Log.error(exception: exception) { "取得しておいた更新を適用できなかった" }
      @installer.discard
      HandOver::Failed
    end

    # 実行ファイルが正規のパスに無いことを利用者へ伝える。
    #
    # 起動時に起きた場合、この時点ではトレイも言語の設定もまだ無い。
    # 印だけ立てておき、設定を読んだ後に呼び直す。
    # 手で戻してもらう案内であり、選んだ言語で出す必要がある。
    private def notify_update_broken : Nil
      return unless @update_broken
      return if @update_broken_notified
      return unless @errors.notify(
                      Runtime::I18n.t("notify.update_broken.title"),
                      Runtime::I18n.t("notify.update_broken.body"),
                    )

      @update_broken_notified = true
    end

    # 利用者の操作で、その場で置き換えて入れ替わる。
    #
    # 押した人へは結末に合うものだけを返す。
    # 置き換えが済んでいるのに取り直しを勧めたり、
    # 無効にした操作を勧めたりすると、その場で確かめようがない。
    private def apply_update_now : Nil
      if @update_broken
        Log.info { "実行ファイルが正規のパスに無いため適用しない" }
        notify_update_broken
        return
      end

      case hand_over_to_staged
      in .handed?, .superseded?
        @stopping = true
      in .replaced?
        # 置き換えは済んでいる。起動し直せなかっただけであり、取り直す必要は無い。
        report_update("update_relaunch_failed")
      in .failed?
        report_update("update_apply_failed")
      in .broken?
        # 復旧の案内は hand_over_to_staged が出している。重ねない。
      in .postponed?
        report_update("update_postponed")
      in .none?
        Log.info { "取得しておいた更新が無いため適用しない" }
      end

      @update_staged_tag = @installer.staged(@config.current.update.channel).try(&.tag)
      update_tray_state
    end

    # ダウンロードや適用の結末を知らせる。
    #
    # バルーンに加えて、ダッシュボードの更新のページの 1 行へ見出しを出す。
    # HMD を被っている間はバルーンが見えず、そこで押した操作の結末が届かない。
    private def report_update(key : String, vars = {} of String => String) : Nil
      title = Runtime::I18n.t("notify.#{key}.title")
      @update_notice = "#{Time.local.to_s("%H:%M")} #{title}"
      @errors.notify(title, Runtime::I18n.t("notify.#{key}.body", vars))
    end

    # 置き換えた実行ファイルの起動がどこまで進んだか。
    enum Launch
      # 常駐へ入ったと知らせてきた。
      Ready
      # 起動できなかったか、常駐へ入る前に終わった。
      Gone
      # 生きてはいるが、期限までに知らせてこなかった。
      Unconfirmed
    end

    # 置き換えた実行ファイルを起動し、常駐へ入ったと知らせてくるまで待つ。
    #
    # 起動できたかだけでは判断しない。常駐へ入るのはその先であり、
    # 生きたまま止まっているプロセスと正常に立ち上がったプロセスを区別できない。
    #
    # 待ち方は 2 つを並べて見る。
    #
    # - 知らせが来た → 常駐へ入った。通常はここへ 1 秒かからずに着く
    # - プロセスが終わった → トレイを作れないなどで引き返した。呼び出し側が常駐を取り直す
    #
    # どちらも来なければ期限で切る。そこから先の判断は呼び出し側がミューテックスで行う。
    #
    # 待つあいだ、こちらのトレイはメッセージを処理しない。
    # 通常は 1 秒かからずに終わり、延びるのは何かがおかしいときである。
    # そのときこのプロセスは終わるか常駐を取り直すかのどちらかへ進むため、待たせる先が無い。
    # 他のファイバは sleep のあいだに進む。
    private def launch_replacement : Launch
      # 待ち受けは起動より前に用意する。
      # 後に作ると、その間に来た知らせを取り落として期限まで待つことになる。
      #
      # 用意できなくても起動そのものは進める。知らせを受け取れないだけであり、
      # 期限まで待った後の判断はミューテックスが行う。ここで諦めると置き換えが進まない。
      event = Runtime::Win32.create_ready_event(READY_EVENT_NAME)
      Log.error { "常駐へ入った知らせを受け取れない。期限まで待つことになる" } unless event

      begin
        process = Process.new(Runtime::Paths.executable_path, [] of String)
      rescue exception
        Log.error(exception: exception) { "置き換えた実行ファイルを起動できなかった" }
        return Launch::Gone
      end

      deadline = Time.instant + READY_TIMEOUT
      loop do
        return Launch::Ready if event && Runtime::Win32.event_signaled?(event)

        if process.terminated?
          Log.error { "置き換えた実行ファイルが常駐へ入る前に終わった" }
          return Launch::Gone
        end

        break if Time.instant >= deadline
        sleep READY_POLL
      end

      Log.error do
        "置き換えた実行ファイルが #{READY_TIMEOUT.total_seconds.to_i} 秒たっても常駐へ入ったと知らせてこない"
      end
      Launch::Unconfirmed
    ensure
      Runtime::Win32.close_event(event) if event
    end

    # 見つけている版のアセットを取得して、次の起動に備える。
    #
    # 取得は利用者が押したときだけ行う。数 MB を黙って運ばない。
    # 待ちは別のファイバで行う。主ループの中で待つとトレイの操作も SteamVR の終了の確認も止まる。
    private def download_update : Nil
      return if @update_downloading

      channel = @config.current.update.channel
      release = @update.available(channel)
      unless release
        Log.info { "取得の対象になる版が見つかっていない" }
        return
      end

      unless release.asset
        report_update("update_no_asset")
        return
      end

      @update_downloading = true
      update_tray_state
      @errors.notify(
        Runtime::I18n.t("notify.update_downloading.title"),
        Runtime::I18n.t("notify.update_downloading.body", {"version" => release.tag}),
      )

      spawn do
        begin
          if @installer.download(release)
            # 取得の最中にチャンネルが変わっていないかを見る。
            #
            # 変わっていれば、取ってきたのは今の設定に無い版である。
            # 置き換えは次の起動で走るため、そのまま残すと、stable を選び直した後に
            # プレリリースが入る。実行中より新しいかどうかでは、これを止められない。
            if channel == @config.current.update.channel
              @update_staged_tag = release.tag
              report_update("update_downloaded", {"version" => release.tag})
            else
              Log.info do
                "取得の最中にチャンネルが変わったため取得したものを捨てる: " \
                "#{release.tag}（#{channel} → #{@config.current.update.channel}）"
              end
              @installer.discard
              @update_staged_tag = nil
            end
          end
        rescue exception
          # 取ってきたものは Installer が捨てている。押し直せば取り直せる。
          Log.error(exception: exception) { Runtime::I18n.log_text("error.update_download") }
          report_update("update_download_failed")
        ensure
          @update_downloading = false
          update_tray_state
        end
      end
    end

    # トレイに出す、更新の進み具合。
    private def update_progress : Runtime::Tray::UpdateState
      # 実行ファイルが無い間は何も出さない。
      # 取得済みは残っているが、もう一度適用させると apply の先頭で
      # 退避しておいた .old を消すことになり、復旧の材料を両方とも失う。
      return Runtime::Tray::UpdateState::None if @update_broken
      return Runtime::Tray::UpdateState::Downloading if @update_downloading
      return Runtime::Tray::UpdateState::Staged if @update_staged_tag
      release = @update.available(@config.current.update.channel)
      return Runtime::Tray::UpdateState::Available if release && release.asset

      Runtime::Tray::UpdateState::None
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
      # 設定を書く役目を渡した後は書かない。常駐している側と重なる。
      #
      # ただし保留には残す。渡しに失敗して常駐を続けた場合、
      # ここで落とすと決着がディスクへ残らないまま次の起動を迎える。
      if @config_handed_over
        @steamvr_record_pending = {registered, exe_path}
        return
      end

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

      remember_notified_update if @update_record_pending
    end

    # 書き切れていない記録があるか。
    private def records_pending? : Bool
      !@steamvr_record_pending.nil? || @update_record_pending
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
      in .check_update?
        check_update(manual: true)
      in .download_update?
        download_update
      in .apply_update?
        apply_update_now
      in .open_release_page?
        open_release_page
      in .remember_height?
        notify_height(@height.remember)
      in .restore_height?
        notify_height(@height.restore)
      in .forget_height?
        notify_height(@height.forget)
      in .toggle_anchor?
        @anchor.toggle
      in .re_anchor?
        @anchor.anchor
      in .install_driver?
        install_driver
      in .remove_driver?
        remove_driver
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

    # 睡眠モードの切り替わりをログへ残す。
    # 高さを戻さなかった理由を後から追うときに、その時点で睡眠モードだったかが要る。
    private def log_oyasumivr_status : Nil
      status = @oyasumivr.status
      return if status == @oyasumivr_status

      @oyasumivr_status = status
      case status
      in .disabled?  then Log.info { "OyasumiVR 連携: 使わない" }
      in .not_found? then Log.info { "OyasumiVR 連携: OyasumiVR を見つけていない" }
      in .connected? then Log.info { "OyasumiVR 連携: 睡眠モードは切れている" }
      in .asleep?    then Log.info { "OyasumiVR 連携: 睡眠モードに入っている" }
      end
    end

    # 高さの手動の操作の結末を知らせる。
    # 押した人へは必ず返す。黙ると無反応と区別が付かない。
    private def notify_height(result : Height::ManualResult) : Nil
      value = {"value" => "%.2f" % result.value.abs}
      title, body =
        case result.outcome
        in .remembered?
          {"notify.height_remembered.title", "notify.height_remembered.body"}
        in .restored?
          direction = result.value > 0 ? "notify.height_restored.body_lowered" : "notify.height_restored.body_raised"
          {"notify.height_restored.title", direction}
        in .already_there?
          {"notify.height_already_there.title", "notify.height_already_there.body"}
        in .not_tracked?
          {"notify.height_not_tracked.title", "notify.height_not_tracked.body"}
        in .nothing_remembered?
          {"notify.height_nothing_remembered.title", "notify.height_nothing_remembered.body"}
        in .forgotten?
          {"notify.height_forgotten.title", "notify.height_forgotten.body"}
        in .nothing_to_forget?
          {"notify.height_nothing_to_forget.title", "notify.height_nothing_to_forget.body"}
        in .out_of_range?
          {"notify.height_out_of_range.title", "notify.height_out_of_range.body"}
        in .write_failed?
          {"notify.height_write_failed.title", "notify.height_write_failed.body"}
        end
      title_text = Runtime::I18n.t(title)
      body_text = Runtime::I18n.t(body, value)
      # HMD を被っている間はバルーンが見えないので、ダッシュボードのタブにも同じ結末を出す。
      @height_notice = "#{Time.local.to_s("%H:%M")} #{title_text}: #{body_text}"
      @errors.notify(title_text, body_text)
      # 手動の操作は、押した人がその場で結末を待っている。音も鳴らす。
      @xsoverlay.notify(XSOverlay::Notification.new(title_text, body_text))
    end

    # 自動の判定の結末を XSOverlay へ出す。
    #
    # 出すのは、基準位置を戻したときと、戻すべきなのに戻せなかったときだけである。
    # 睡眠モードの間は出さない。寝ている人の目の前に通知を出すことになる。
    # 睡眠モードを読んでいない場合は寝ているかが分からないので、音を鳴らさずに出す。
    private def notify_record(record : Height::Record) : Nil
      key = case record.outcome
            when .corrected?    then "notify.height_auto_corrected"
            when .out_of_range? then "notify.height_auto_out_of_range"
            when .write_failed? then "notify.height_auto_failed"
            when .gave_up?      then "notify.height_auto_failed"
            end
      return unless key
      return if @oyasumivr.enabled? && @oyasumivr.state.asleep?

      value = {"value" => "%.2f" % record.height_delta.abs, "horizontal" => "%.2f" % record.horizontal_delta}
      @xsoverlay.notify(XSOverlay::Notification.new(
        Runtime::I18n.t("#{key}.title"), Runtime::I18n.t("#{key}.body", value), silent: true))
    rescue exception
      Log.warn(exception: exception) { "XSOverlay への通知に失敗した" }
    end

    # 足の向きの固定の結末を知らせる。
    #
    # 知らせ方は 3 つある。振動は寝た姿勢のまま分かり、タブの 1 行は HMD を被ったまま読める。
    # バルーンは HMD を外しているときのためのもので、利用者が自分で操作したときだけ出す。
    private def on_anchor_event(event : Anchor::Event) : Nil
      outcome = event.outcome
      case
      when outcome.anchored?
        @haptics.play(Input::PATTERN_ANCHORED)
        show_marker(event.targets)
      when outcome.released?
        @haptics.play(Input::PATTERN_RELEASED) unless event.reason.shutdown?
        @marker.hide
      else
        @haptics.play(Input::PATTERN_FAILED)
      end

      title = Runtime::I18n.t(outcome.success? || outcome.not_anchored? ? "notify.anchor.title_ok" : "notify.anchor.title_failed")
      body = anchor_message(event)
      @height_notice = "#{Time.local.to_s("%H:%M")} #{title}: #{body}"
      update_tray_state
      return unless event.reason.manual?

      # 手動の操作は、利用者が結末を待っている。HMD を被っている間はバルーンが見えないので、
      # XSOverlay へも出す。睡眠モードへの連動と、ドライバの側で外れた場合は出さない。
      # 寝ている人の目の前に出さないためである。
      @errors.notify(title, body)
      @xsoverlay.notify(XSOverlay::Notification.new(title, body))
    end

    private def anchor_message(event : Anchor::Event) : String
      key =
        case event.outcome
        in .anchored?            then event.saved ? "notify.anchor.anchored_saved" : "notify.anchor.anchored"
        in .released?            then event.reason.driver? ? "notify.anchor.released_by_driver" : "notify.anchor.released"
        in .not_anchored?        then "notify.anchor.not_anchored"
        in .disabled?            then "notify.anchor.disabled"
        in .not_connected?       then "notify.anchor.not_connected"
        in .driver_missing?      then "notify.anchor.driver_missing"
        in .driver_incompatible? then "notify.anchor.driver_incompatible"
        in .hook_missing?        then "notify.anchor.hook_missing"
        in .no_trackers?         then "notify.anchor.no_trackers"
        in .no_head?             then "notify.anchor.no_head"
        in .no_hips?             then "notify.anchor.no_hips"
        in .rejected?            then "notify.anchor.rejected"
        end
      mode = Runtime::I18n.t(event.mode.direction? ? "anchor.mode.direction" : "anchor.mode.freeze")
      Runtime::I18n.t(key, {"mode" => mode, "system" => @config.current.anchor.tracking_system})
    end

    # 固定した向きを示す矢印を体の上へ出す。出せなくても固定は働くので、失敗は握る。
    private def show_marker(targets : Array(Anchor::Target)) : Nil
      @errors.guard("error.marker") do
        hips = targets.select(&.role.hips?).map(&.index)
        feet = targets.select(&.role.foot?).map(&.index)
        @marker.show(hips, feet, @marker_duration)
      end
    end

    # ドライバの登録を読み直すまでの間隔。
    DRIVER_STATUS_TTL = 2.seconds

    # ドライバの登録の様子。短い間は、前に読んだものを返す。
    private def driver_status : Driver::Status
      now = Time.instant
      if cached = @driver_status
        return cached[0] if now - cached[1] < DRIVER_STATUS_TTL
      end

      status = @driver.status
      @driver_status = {status, now}
      status
    end

    # SteamVR がドライバを読み込み終えているか。読み込み終えていれば、登録を変えても反映は次の起動になる。
    #
    # SteamVR につながっていなくても、ドライバが応答するなら動いている。
    private def driver_loaded? : Bool
      @openvr.opened? || @anchor.link.ready? || @anchor.link.incompatible?
    end

    private def install_driver : Nil
      report_driver(@driver.install(driver_loaded?))
    end

    private def remove_driver : Nil
      report_driver(@driver.remove(driver_loaded?))
    end

    # ダッシュボードの更新のページへ出す、更新の様子。
    private def update_state : Dashboard::UpdateState
      section = @config.current.update
      phase = update_phase(section.channel)
      tag =
        case phase
        when .staged?                               then @update_staged_tag
        when .available?, .no_asset?, .downloading? then @update.available(section.channel).try(&.tag)
        end
      Dashboard::UpdateState.new(
        phase: phase,
        version: VERSION,
        channel: section.channel,
        tag: tag,
        auto_check: section.check_enabled,
        checked_at: @update_last_channel == section.channel ? @update_checked_at : nil,
        notice: @update_notice,
      )
    end

    # 更新がどこまで進んでいるか。
    #
    # 進んでいる操作を先に見る。ダウンロード済みの版がある間は、そのあとの確認の結末より、適用できることを出す。
    # 並びはトレイの項目の選び方（update_progress）と揃えてある。
    private def update_phase(channel : String) : Dashboard::UpdatePhase
      return Dashboard::UpdatePhase::Broken if @update_broken
      return Dashboard::UpdatePhase::Downloading if @update_downloading
      return Dashboard::UpdatePhase::Staged if @update_staged_tag
      return Dashboard::UpdatePhase::Checking if @update_checking
      if release = @update.available(channel)
        return release.asset ? Dashboard::UpdatePhase::Available : Dashboard::UpdatePhase::NoAsset
      end
      # 比べられない版では、押しても確認を行わない。押す前からそう出しておく。
      return Dashboard::UpdatePhase::Unknown unless Update::Version.parse?(VERSION)

      # 直近の確認が今のチャンネルのものなら、その結末を出す。取れなかったことは、ここにしか残らない。
      if @update_last_channel == channel && (result = @update_last_result)
        case result.outcome
        in .unreachable?             then return Dashboard::UpdatePhase::Unreachable
        in .incomplete?              then return Dashboard::UpdatePhase::Incomplete
        in .unknown?                 then return Dashboard::UpdatePhase::Unknown
        in .up_to_date?, .available? then return Dashboard::UpdatePhase::UpToDate
        end
      end
      return Dashboard::UpdatePhase::Unchecked unless @update.checked?(channel)

      @update.complete? ? Dashboard::UpdatePhase::UpToDate : Dashboard::UpdatePhase::Incomplete
    end

    # 起動のときに、登録してあるドライバを本体の版へ合わせ、使わなくなった版のフォルダを消す。
    #
    # 自動更新は実行ファイルだけを入れ替える。ここで合わせないと、本体だけが新しくなって版がずれる。
    # 付け替えたドライバが働くのは、次に SteamVR を起動したときである。
    private def refresh_driver : Nil
      @errors.guard("error.driver") do
        outcome = @driver.refresh(driver_loaded?)
        # 付け替えに失敗したときは片付けない。登録がどうなったかを確かめられておらず、消すと登録先を失いうる。
        @driver.clean if outcome.nil? || outcome.success?
        next unless outcome

        @driver_status = nil
        @driver_notice = "#{Time.local.to_s("%H:%M")} #{driver_message(outcome, refreshed: true)}"
        update_tray_state
        # 付け替えに成功しただけなら、知らせない。動いているドライバがそのまま使えることが多く、利用者が行うことは無い。
        # 通信の形式が変わって使えないときは、足の向きの固定の側が「再起動待ち」を出す。
        next if outcome.success?

        @errors.notify(Runtime::I18n.t("notify.driver.title_failed"), driver_message(outcome, refreshed: true))
      end
    end

    # 導入と取り外しの結末を知らせる。
    #
    # ダッシュボードのページの 1 行と、バルーン、XSOverlay へ出す。
    # 利用者が自分で押した操作なので、HMD を被っていても外していても結末が届くようにする。
    private def report_driver(outcome : Driver::Outcome) : Nil
      @driver_status = nil
      body = driver_message(outcome)
      title = Runtime::I18n.t(outcome.success? ? "notify.driver.title_ok" : "notify.driver.title_failed")
      @driver_notice = "#{Time.local.to_s("%H:%M")} #{body}"
      update_tray_state
      @errors.notify(title, body)
      @xsoverlay.notify(XSOverlay::Notification.new(title, body))
    end

    private def driver_message(outcome : Driver::Outcome, refreshed : Bool = false) : String
      key =
        case outcome
        in .installed?
          if refreshed
            "notify.driver.refreshed"
          else
            driver_loaded? ? "notify.driver.installed_restart" : "notify.driver.installed"
          end
        in .removed?            then driver_loaded? ? "notify.driver.removed_restart" : "notify.driver.removed"
        in .not_registered?     then "notify.driver.not_registered"
        in .not_bundled?        then "notify.driver.not_bundled"
        in .steam_vr_not_found? then "notify.driver.steamvr_not_found"
        in .write_failed?       then "notify.driver.write_failed"
        in .register_failed?    then "notify.driver.register_failed"
        end
      Runtime::I18n.t(key, {"version" => VERSION})
    end

    private def driver_state : Dashboard::DriverState
      Dashboard::DriverState.new(driver_status, @anchor.link, @openvr.opened?, VERSION, @driver_notice)
    end

    # 足の向きの固定に関わる 1 拍。
    #
    # 長押しと振動は主ループの 1 拍ごとに見る。振動は数ミリ秒おきに鳴らし続ける必要がある。
    # ドライバへの問い合わせは usecase の側が 1 秒ごとに間引く。
    private def step_anchor : Nil
      @errors.guard("error.long_press") do
        step_steer
        if @openvr.opened? && @long_press.step
          # 向きを決めている間の長押しは、切り替えではなく、その向きの保存に使う。
          @steer.active? ? confirm_steer : @anchor.toggle
        end
        @haptics.step
      end
      @errors.guard("error.anchor") { @anchor.step }
      @errors.guard("error.marker") do
        preview_direction
        @marker.step
      end
      @tray.anchored = @anchor.anchored?
    end

    # コントローラーで向きを決めている間、指された向きを、決めようとしている向きへ写す。
    private def step_steer : Nil
      return unless @steer.active?

      # 保存できない状況になったら、続けても決められないのでやめる。
      unless @openvr.opened? && @anchor.settings.enabled && !@config_handed_over
        @steer.stop
        return
      end

      if heading = @steer.step
        @aim.point(heading * 180.0 / Math::PI)
      elsif @steer.expired?
        @steer.stop
        Log.info { "コントローラーでの固定方向の設定を、操作が無いためやめた" }
        @haptics.play(Input::PATTERN_RELEASED)
        note(Runtime::I18n.t("dashboard.aim.steer_expired"))
      end
    end

    # コントローラーで向きを決めるのを始める。始めていれば、やめる。
    private def toggle_steer : Nil
      if @steer.active?
        @steer.stop
        return
      end

      @steer.start
      Log.info { "コントローラーでの固定方向の設定を始めた" }
      @haptics.play(Input::PATTERN_READY)
    end

    # コントローラーで決めた向きを保存し、その向きで固定する。
    #
    # 保存と固定を 1 回の長押しで済ませる。寝た姿勢のまま、決めた向きが体にどう働くかをその場で確かめられる。
    # 姿勢をそのまま保つ方式では固定方向を使わないので、保存だけを行う。
    private def confirm_steer : Nil
      degrees = @aim.degrees
      @steer.stop
      unless save_setting(&.with_anchor_direction(degrees))
        @haptics.play(Input::PATTERN_FAILED)
        return
      end

      Log.info { "コントローラーで決めた固定方向を保存した（#{degrees} 度）" }
      note(Runtime::I18n.t("dashboard.direction.saved_notice", {"value" => Dashboard::Presenter.degrees(degrees)}))
      if @anchor.settings.mode.direction?
        @anchor.anchor
      else
        @haptics.play(Input::PATTERN_ANCHORED)
      end
    end

    # 足の固定方向を決めている間、決めようとしている向きの矢印を体の上へ出し続ける。
    #
    # 画面で決めている間は、画面を離れるか、ダッシュボードを閉じたら消す。
    # コントローラーで決めている間は、ダッシュボードを閉じても出し続ける。
    private def preview_direction : Nil
      aiming = @steer.active? || @dashboard.try(&.aiming?)
      unless @openvr.opened? && @anchor.settings.enabled && aiming
        @marker.beam(false)
        @marker.end_preview
        return
      end

      targets = @anchor.watch
      hips = targets.select(&.role.hips?).map(&.index)
      feet = targets.select(&.role.foot?).map(&.index)
      # 光の線は、コントローラーで向きを決めている間だけ出す。
      @marker.beam(@steer.active?)
      @marker.preview(@aim.degrees * Math::PI / 180.0, hips, feet)
    end

    # ダッシュボードのタブを、設定の有効と無効に合わせる。
    private def sync_dashboard(root : ::Config::Root) : Nil
      if root.dashboard.enabled
        @dashboard ||= build_dashboard unless @dashboard_failed
      else
        @dashboard.try(&.stop)
        @dashboard = nil
      end
    end

    # SteamVR のダッシュボードのタブを組み立てる。
    #
    # OpenVR の接続は、ほかの機能と同じものを借りる。初期化は 1 プロセスに 1 回だけである。
    # Windows 以外では描画先が無いので、タブは作らない。
    private def build_dashboard : Dashboard::Usecase?
      {% if flag?(:windows) %}
        translate = ->(key : String, vars : Hash(String, String)) { Runtime::I18n.t(key, vars) }
        presenter = Dashboard::Presenter.new(translate)
        settings = build_dashboard_settings(translate)
        guide = Dashboard::Guide.new(translate)
        font = Runtime::I18n.t("dashboard.font_family_windows")
        Dashboard::Usecase.new(
          Dashboard::SharedOpenVROverlay.new(
            -> { @openvr.opened? },
            -> { @openvr.session },
            ->(version : String) { @openvr.interface(version) },
            Dashboard::D3D11Texture.new,
          ),
          Dashboard::View.new(->(key : String) { Runtime::I18n.t(key) }),
          Runtime::I18n.t("dashboard.tab_name"),
          -> do
            canvas = @dashboard_canvas ||= begin
              created = Dashboard::GdiplusCanvas.create(
                Dashboard::View::WIDTH, Dashboard::View::HEIGHT, Dashboard::View::PIXEL_SCALE)
              created.try(&.font_family=(font))
              created.as(Dashboard::Canvas?)
            end
            canvas
          end,
          -> { presenter.snapshot(dashboard_state, settings.tabs, settings.bar, guide.tabs(@config.current)) },
          -> { Dashboard::GdiplusCanvas.create(Dashboard::Icon::SIZE, Dashboard::Icon::SIZE).as(Dashboard::Canvas?) },
          # 押された操作は溜めておき、画面の 1 拍を抜けてから行う（step_dashboard）。
          ->(action : String) { @dashboard_actions << action; nil },
          icon_inverted: Dashboard::Icon.inverted?(VERSION),
          change: ->(key : String, direction : Int32) { @dashboard_events << -> { settings.press(key, direction) }; nil },
          input: ->(key : String, text : String) { @dashboard_events << -> { settings.input(key, text) }; nil },
        )
      {% else %}
        nil
      {% end %}
    end

    # タブの設定のページの中身を組み立てる。
    private def build_dashboard_settings(translate : Proc(String, Hash(String, String), String)) : Dashboard::Settings
      hooks = Dashboard::Settings::Hooks.new
      hooks.oyasumivr_status = -> { Runtime::I18n.t("settings.status.oyasumivr.#{@oyasumivr.status.to_s.underscore}") }
      hooks.anchor_status = -> { Runtime::I18n.t("settings.status.anchor.#{@anchor.link.to_s.underscore}") }
      # 設定を書く役目を別のプロセスへ渡した後は書かない。同じ一時ファイルを 2 つのプロセスが使うことになる。
      hooks.writable = -> { !@config_handed_over }
      Dashboard::Settings.new(@config, translate, VERSION, hooks)
    end

    private def dashboard_state : Dashboard::State
      Dashboard::State.new(
        phase: @height.phase,
        mode: @height.settings.mode,
        lost_count: @height.lost_count,
        remembered_height: @height.remembered_height,
        oyasumivr: @oyasumivr.status,
        notice: @height_notice,
        history: @height.history,
        anchor: anchor_state,
        direction: direction_state,
        aim: aim_state,
        driver: driver_state,
        update: update_state,
      )
    end

    private def direction_state : Dashboard::DirectionState?
      settings = @anchor.settings
      return nil unless settings.enabled

      anchor = @config.current.anchor
      Dashboard::DirectionState.new(anchor.direction_deg, anchor.auto_lie, settings.mode)
    end

    # 向きを決める画面の内容。設定を書けない間は nil にして、画面を開けなくする。
    private def aim_state : Dashboard::AimState?
      return nil unless @anchor.settings.enabled
      return nil if @config_handed_over

      Dashboard::AimState.new(@aim.degrees, @aim.dirty?, @aim.can_fit?, @aim.body, @steer.active?,
        grip: @steer.button != Input::Steer::BUTTON)
    end

    private def anchor_state : Dashboard::AnchorState?
      return nil unless @anchor.settings.enabled

      status = @anchor.status
      correction = status ? status.stage1.correction + status.stage2.correction : 0.0
      Dashboard::AnchorState.new(
        @anchor.link, @anchor.anchored?, @anchor.settings.mode, correction * 180.0 / Math::PI,
        waiting: @anchor.settings.auto_lie && @anchor.settings.mode.direction? && !@anchor.anchored?)
    end

    # ダッシュボードのタブを 1 拍進め、押された操作を行う。
    #
    # 例外が出たらタブを止める。タブは見るためのもので、無くても高さの保護は働く。
    private def step_dashboard : Nil
      @dashboard.try(&.tick)
      until @dashboard_actions.empty?
        case @dashboard_actions.shift
        when Dashboard::Presenter::ACTION_REMEMBER then handle(Runtime::Tray::Command::RememberHeight)
        when Dashboard::Presenter::ACTION_RESTORE  then handle(Runtime::Tray::Command::RestoreHeight)
        when Dashboard::Presenter::ACTION_FORGET   then handle(Runtime::Tray::Command::ForgetHeight)
        when Dashboard::Presenter::ACTION_ANCHOR   then handle(Runtime::Tray::Command::ToggleAnchor)
        when Dashboard::Presenter::ACTION_AUTO_RESTORE
          # 入でなければ入にする。オフにしてあった場合も、押した人が求めているのは自動の復元である。
          # 切にするときは「記録のみ」へ戻す。ずれの記録は、切にしている間も判定の値を見直す材料になる。
          enabled = !@height.settings.mode.restore?
          if save_setting(&.with_height_mode(enabled ? "restore" : "observe"))
            note(Runtime::I18n.t(auto_restore_notice(enabled)))
          end
        when Dashboard::Presenter::ACTION_AUTO_LIE
          enabled = !@config.current.anchor.auto_lie
          if save_setting(&.with_anchor_auto_lie(enabled))
            note(Runtime::I18n.t(enabled ? "dashboard.direction.auto_turned_on" : "dashboard.direction.auto_turned_off"))
          end
        when Dashboard::Presenter::ACTION_DRIVER_INSTALL  then handle(Runtime::Tray::Command::InstallDriver)
        when Dashboard::Presenter::ACTION_DRIVER_REMOVE   then handle(Runtime::Tray::Command::RemoveDriver)
        when Dashboard::Presenter::ACTION_UPDATE_CHECK    then handle(Runtime::Tray::Command::CheckUpdate)
        when Dashboard::Presenter::ACTION_UPDATE_DOWNLOAD then handle(Runtime::Tray::Command::DownloadUpdate)
        when Dashboard::Presenter::ACTION_UPDATE_APPLY    then handle(Runtime::Tray::Command::ApplyUpdate)
        when Dashboard::View::ACTION_OPEN_DIRECTION       then @aim.open
        when Dashboard::View::ACTION_CLOSE_DIRECTION      then @steer.stop
        when Dashboard::Presenter::ACTION_AIM_STEER       then toggle_steer
        when Dashboard::Presenter::ACTION_AIM_LEFT        then @aim.turn(1)
        when Dashboard::Presenter::ACTION_AIM_RIGHT       then @aim.turn(-1)
        when Dashboard::Presenter::ACTION_AIM_FIT         then @aim.fit
        when Dashboard::Presenter::ACTION_AIM_RESET       then @aim.reset
        when Dashboard::Presenter::ACTION_AIM_SAVE
          degrees = @aim.degrees
          @steer.stop
          if save_setting(&.with_anchor_direction(degrees))
            note(Runtime::I18n.t("dashboard.direction.saved_notice", {"value" => Dashboard::Presenter.degrees(degrees)}))
          end
        end
      end
      until @dashboard_events.empty?
        @dashboard_events.shift.call
      end
    rescue exception
      Log.error(exception: exception) { "ダッシュボードの処理で例外が出たため、タブを止める" }
      @dashboard.try(&.stop) rescue nil
      @dashboard = nil
      @dashboard_failed = true
    end

    # 「自動で復元」を切り替えた結末の文。
    #
    # 入にしても、睡眠モードに連動させている間は、睡眠モードに入るまで戻さない。
    # それを添えないと、入にしたのに戻らないように見える。
    private def auto_restore_notice(enabled : Bool) : String
      return "dashboard.height.auto_turned_off" unless enabled

      @oyasumivr.enabled? ? "dashboard.height.auto_turned_on_sleep" : "dashboard.height.auto_turned_on"
    end

    # 状態のページの 1 行へ、時刻を付けて結末を出す。
    private def note(text : String) : Nil
      @height_notice = "#{Time.local.to_s("%H:%M")} #{text}"
    end

    # 状態のページのボタンで変える設定を書く。書けたかを返し、書けなかった理由は状態のページの 1 行へ出す。
    private def save_setting(& : ::Config::Root -> ::Config::Root) : Bool
      # 設定を書く役目を別のプロセスへ渡した後は書かない。
      if @config_handed_over
        note(Runtime::I18n.t("dashboard.settings.updating"))
        return false
      end

      # 設定ファイルを読めていない間は、書かずに反映だけが行われる。保存できたとは知らせない。
      # 読めなかったファイルをここで置き換えることもしない。画面に出していない項目まで既定値へ戻してしまう。
      unless @config.readable?
        note(Runtime::I18n.t("dashboard.direction.unreadable"))
        return false
      end

      errors = begin
        @config.save(yield @config.current)
      rescue exception
        # 権限や容量の不足で書けなかった。タブは止めずに、書けなかったことを 1 行へ出す。
        Log.error(exception: exception) { "状態のページからの設定を保存できなかった" }
        note(Runtime::I18n.t("dashboard.settings.cannot_save"))
        return false
      end
      return true if errors.empty?

      Log.error { "状態のページからの設定を保存できなかった: #{errors.join(" / ")}" }
      note(Runtime::I18n.t("dashboard.settings.cannot_save"))
      false
    end

    # 見つけている版のリリースページを開く。
    private def open_release_page : Nil
      url = @update.available(@config.current.update.channel).try(&.url)
      return unless url

      unless url.starts_with?(RELEASE_PAGE_PREFIX)
        Log.error { "リリースページとして開けない URL のため開かない: #{url}" }
        return
      end
      open_with_shell(url)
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
      @tray.anchored = @anchor.anchored?
      @tray.update_state = update_progress
      driver = driver_status
      @tray.driver_state = case driver.registration
                           in .none?              then Runtime::Tray::DriverState::None
                           in .current?           then Runtime::Tray::DriverState::Current
                           in .stale?, .external? then Runtime::Tray::DriverState::Other
                           end
      @tray.driver_installable = driver.bundled && driver.steamvr_found
      @tray.driver_removable = driver.steamvr_found
      @tray.release_page_available = !@update.available(@config.current.update.channel).nil?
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
      check_update if @scheduler.check_update?
      @scheduler.step
      @oyasumivr.tick
      log_oyasumivr_status
      @errors.guard("error.height_poll") { @height.step } if @scheduler.poll_height?
      step_anchor
      step_dashboard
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
    # 同期が自動起動を有効に戻す。更新の通知であれば同じ版のバルーンがまた出る。
    #
    # 例外は握る。終了の途中であり、ここで抜けると残りの後始末が走らない。
    private def flush_records : Nil
      # 設定を書く役目を渡した後は書かない。
      # 渡す前に書き切ってあり、ここで書くと常駐している側と重なる。
      return if @config_handed_over

      retry_records
    rescue exception
      Log.error(exception: exception) { "終了時の記録の書き戻しに失敗した" }
    end

    # アダプタの生存期間は composition root が持つ。
    private def shutdown : Nil
      Log.info { "KxSleepKeeper を終了する" }
      flush_records
      # 固定を解いてから終える。解かないと、ドライバが自分で解くまでの 10 秒、外す手段が無い。
      @anchor.shutdown rescue nil
      @marker.hide rescue nil
      @tray.stop rescue nil
      # タブは OpenVR の接続を借りているので、接続を閉じる前に片付ける。
      @dashboard.try(&.stop) rescue nil
      @xsoverlay.stop rescue nil
      @openvr.close rescue nil
    end
  end
end

# 埋めてあるドライバを、指定のフォルダへ書き出して終える。
#
# ビルドの検査のための入口である。ドライバが実行ファイルへ正しく埋まり、読み出せることを、
# SteamVR の無い CI で確かめるのに使う。常駐は始めず、設定にもログにも触らない。
if ARGV.size == 2 && ARGV[0] == "--extract-driver"
  files = Driver::ResourceBundle.new.files
  exit 1 unless files
  begin
    Driver.write(files, ARGV[1])
  rescue
    exit 1
  end
  exit 0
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
