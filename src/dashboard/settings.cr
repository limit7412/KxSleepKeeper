require "log"
require "../config/models"
require "../config/usecase"
require "./models"

module Dashboard
  # ダッシュボードの設定画面の中身。
  #
  # 設定ファイルの項目のうち、利用者が編集するものをタブに分けて並べる。
  # 押した値は下書きへ入るだけで、保存のボタンを押したときに検証して書き、動作へ反映する。
  # 押すたびに反映すると、ずれの下限と上限のように組で意味を持つ値が、片方だけ変わった状態で働く。
  #
  # 値の入れ物と、行を作る小道具（check、choice、spin など）は、ライブラリの OvrOverlaykit::SettingsForm が持つ。
  # 画面の値は、行の名前をキーにした入れ物に持つ。設定をそこへ流し込み（load_draft）、
  # 保存のときに入れ物から設定を組み立てる（collect）。
  #
  # 数値はどれも左右のボタンで動かせる。寝た姿勢では、SteamVR のキーボードで打つより押すほうが楽である。
  class Settings < OvrOverlaykit::SettingsForm
    Log = ::Log.for("dashboard")

    HEIGHT_MODES    = ::Config::Usecase::HEIGHT_MODES
    ANCHOR_MODES    = ::Config::Usecase::ANCHOR_MODES
    INPUT_BUTTONS   = ::Config::Usecase::INPUT_BUTTONS
    INPUT_HANDS     = ::Config::Usecase::INPUT_HANDS
    LOG_LEVELS      = ::Config::Usecase::LOG_LEVELS
    LANGUAGES       = ::Config::Usecase::LANGUAGES
    UPDATE_CHANNELS = ::Config::Usecase::UPDATE_CHANNELS

    # 小数の行が値を持つときの倍率。0.01 刻みの整数で持つ。
    DECIMAL_SCALE = 100

    KEY_SAVE    = SETTINGS_SAVE
    KEY_DISCARD = SETTINGS_DISCARD

    # 設定の外にある状態。composition root が渡す。
    class Hooks
      # OyasumiVR との連携のいまの状態を表す文。
      property oyasumivr_status : Proc(String) = -> { "" }
      # 足の向きの固定のドライバのいまの状態を表す文。
      property anchor_status : Proc(String) = -> { "" }
      # 設定ファイルへ書いてよいか。更新の適用中は書かない。
      property writable : Proc(Bool) = -> { true }
    end

    getter hooks : Hooks

    def initialize(
      @config : ::Config::Usecase,
      @translate : Proc(String, Hash(String, String), String),
      @version : String,
      @hooks : Hooks = Hooks.new,
    )
      super()
      @base = @config.current
      @draft = @base.dup_snapshot
      # 編集中に、設定が外（設定ファイルの再読み込み）で変わったか。
      @external = false
      # 画面で動かした小数の行の名前。動かしていない行は、設定ファイルにあった値をそのまま書き戻す。
      @moved = Set(String).new
      reset_draft
    end

    # 画面に並べるタブ。呼ぶたびに、いまの下書きと状態から作り直す。
    def tabs : Array(SettingsTab)
      follow_config
      @press.clear
      @type.clear
      [
        tab("height", t("settings.tab.height")) { height_tab },
        tab("anchor", t("settings.tab.anchor")) { anchor_tab },
        tab("input", t("settings.tab.input")) { input_tab },
        tab("sleep", t("settings.tab.sleep")) { sleep_tab },
        tab("notify", t("settings.tab.notify")) { notify_tab },
        tab("general", t("settings.tab.general")) { general_tab },
      ]
    end

    # 下の帯。取り消しと保存のボタン、保存の結果や誤りの文を持つ。
    def bar : SettingsBar
      changed = dirty?
      message = @message
      message = t("settings.external_change") if message.empty? && @external && changed
      SettingsBar.new(
        message: message,
        dirty: changed,
        buttons: [
          Setting.new(KEY_DISCARD, t("settings.footer.discard"), SettingKind::Button, on: changed),
          Setting.new(KEY_SAVE, t("settings.footer.save"), SettingKind::Button, value: "primary", on: true),
        ],
      )
    end

    # 保存していない変更があるか。
    def dirty? : Bool
      collect.to_json != @config.current.to_json
    end

    # 行やボタンが押された。direction は -1（前、減らす）、0（切り替え、押す）、1（次、増やす）。
    def press(key : String, direction : Int32) : Nil
      case key
      when KEY_SAVE    then save
      when KEY_DISCARD then discard
      else                  super
      end
    end

    private def t(key : String, vars = {} of String => String) : String
      @translate.call(key, vars)
    end

    private def invalid_integer(label : String, value : String) : String
      t("dashboard.settings.not_integer", {"label" => label, "value" => value})
    end

    private def invalid_number(label : String, value : String) : String
      t("dashboard.settings.not_number", {"label" => label, "value" => value})
    end

    # 設定が外で変わっていたら追う。
    #
    # 編集していなければ、読み直した内容をそのまま映す。古い下書きを残すと、あとで 1 項目だけ直して保存したときに、
    # 外で変えたほかの項目まで古い値へ戻してしまう。編集中なら捨てず、変わったことだけを知らせる。
    private def follow_config : Nil
      return if @config.current.same?(@base)

      if @edited && differs_from_base?
        # アプリが記録を書いただけなら、利用者の項目は変わっていない。知らせるのは、それ以外が変わったときに限る。
        @external = true if user_items(@config.current) != user_items(@base)
        @base = @config.current
      else
        reset_draft
      end
    end

    # 下書きが、読み込んだときの設定と違うか。
    #
    # 押した値を元へ戻したあとは、編集した印が残っていても、捨てるものが無い。
    # アプリが書く記録（SteamVR の登録、知らせ済みの版）は collect が最新のものへ差し替えるので、比べる前に揃える。
    private def differs_from_base? : Bool
      root = collect
      base = @base.dup_snapshot
      base.steamvr = root.steamvr
      base.update.notified_version = root.update.notified_version
      root.to_json != base.to_json
    end

    # 設定のうち、利用者が編集する項目だけを比べられる形にしたもの。
    private def user_items(root : ::Config::Root) : String
      copy = root.dup_snapshot
      copy.steamvr = ::Config::SteamVRSection.new
      copy.update.notified_version = ""
      copy.to_json
    end

    private def reset_draft : Nil
      @base = @config.current
      @draft = @base.dup_snapshot
      load_draft
      settle
      @external = false
    end

    private def discard : Nil
      reset_draft
      @message = ""
    end

    private def save : Nil
      unless @hooks.writable.call
        @message = t("dashboard.settings.updating")
        return
      end

      # 画面で全項目を確かめたうえでの保存なので、読めなかった設定ファイルもここで置き換える。
      errors = begin
        @config.save(collect, overwrite_unreadable: true)
      rescue exception
        # 権限や容量の不足で書けなかった。下書きは残し、理由を帯へ出す。HMD の中ではログを読めない。
        Log.error(exception: exception) { "ダッシュボードから設定を保存できなかった" }
        @message = failure([exception.message || exception.class.name])
        return
      end
      if errors.empty?
        reset_draft
        @message = t("dashboard.settings.saved")
      else
        @message = failure(errors.map(&.to_s))
      end
    end

    # 下の帯は 1 行しか出せない。最初の誤りを出し、残りは件数で知らせる。
    private def failure(errors : Array(String)) : String
      first = errors.first? || ""
      rest = errors.size > 1 ? t("dashboard.settings.more_errors", {"count" => (errors.size - 1).to_s}) : ""
      "#{t("dashboard.settings.cannot_save")}: #{first.lines.first? || ""}#{rest}"
    end

    # 候補から選ぶ行のうち、候補の文言を辞書から引くもの。group は辞書の中の枠の名前である。
    private def choice(key : String, label : String, items : Array(String), group : String) : Nil
      choice(key, label, items, ->(value : String) { t("settings.choice.#{group}.#{value}") })
    end

    # 小数の行。左右のボタンで step ずつ動かすほか、値を押すとキーボードで打てる。
    #
    # 値は DECIMAL_SCALE 倍の整数で持つ。小数のまま足し引きを重ねると、0.1 を 3 回足した値が 0.3 にならない。
    private def decimal(key : String, label : String, range : Range(Float64, Float64), step : Float64, digits : Int32 = 2) : Nil
      min = scaled(range.begin)
      max = scaled(range.end)
      pitch = scaled(step)
      # 持つ値は、画面に出す桁へ揃えておく。設定ファイルにそれより細かい値があると、
      # 見えていない桁を残したまま左右のボタンで足し引きすることになる。
      # 動かしていない行は decimal_value が元の値を返すので、ここで揃えても設定は変わらない。
      unit = 10 ** (2 - digits)
      value = @numbers[key] = ((@numbers[key]? || min).to_f / unit).round.to_i * unit
      shown = sprintf("%.#{digits}f", value.to_f / DECIMAL_SCALE)
      @rows << Setting.new(key, label, SettingKind::Stepper, value: shown, edit: shown)
      @press[key] = ->(direction : Int32) do
        @numbers[key] = ((@numbers[key]? || min) + direction * pitch).clamp(min, max)
        @moved << key
        touch
      end
      @type[key] = ->(text : String) do
        typed = text.strip.to_f64?
        if typed && typed.finite?
          # 整数へ直す前に範囲へ収める。大きな値をそのまま直すと、桁あふれで例外になる。
          # 画面に出す桁へ丸めて持つ。それより細かく持つと、見えている値と保存する値が食い違う。
          @numbers[key] = scaled(typed.clamp(range.begin, range.end).round(digits))
          @moved << key
          touch
        else
          @message = invalid_number(label, text)
        end
      end
    end

    private def scaled(value : Float64) : Int32
      (value * DECIMAL_SCALE).round.to_i
    end

    # 小数の行の値。画面で動かしていなければ、元の値をそのまま返す。
    #
    # 設定ファイルに 0.125 のような細かい値を手で書いてあるとき、画面の刻みへ丸めた値を返すと、
    # 何も押していないのに「保存していない変更がある」ことになり、保存すると値も変わってしまう。
    #
    # 動かしたかどうかは、行ごとの印で見る。丸めた値が同じかどうかでは見ない。
    # 0.125 の欄へ 0.12 と打った場合、丸めた値は同じでも、利用者は 0.12 を選んでいる。
    private def decimal_value(key : String, original : Float64) : Float64
      number = @numbers[key]?
      return original unless number && @moved.includes?(key)

      number.to_f / DECIMAL_SCALE
    end

    # 以降はタブである。

    private def height_tab : Nil
      choice("height.mode", t("settings.height.mode"), HEIGHT_MODES, "height_mode")
      note(t("settings.height.mode_note"))
      decimal("height.settle_seconds", t("settings.height.settle_seconds"), ::Config::Usecase::HEIGHT_SETTLE_SECONDS, 0.5, digits: 1)
      decimal("height.min_correction_m", t("settings.height.min_correction"), ::Config::Usecase::HEIGHT_MIN_CORRECTION, 0.01)
      decimal("height.max_correction_m", t("settings.height.max_correction"), ::Config::Usecase::HEIGHT_MAX_CORRECTION, 0.1)
      note(t("settings.height.range_note"))
    end

    private def anchor_tab : Nil
      note(t("settings.anchor.status", {"status" => @hooks.anchor_status.call}))
      check("anchor.enabled", t("settings.anchor.enabled"))
      choice("anchor.mode", t("settings.anchor.mode"), ANCHOR_MODES, "anchor_mode")
      note(t("settings.anchor.mode_note"))
      check("anchor.follow_sleep", t("settings.anchor.follow_sleep"))
      note(t("settings.anchor.follow_sleep_note"))
      check("anchor.auto_lie", t("settings.anchor.auto_lie"))
      decimal("anchor.lie_seconds", t("settings.anchor.lie_seconds"), ::Config::Usecase::ANCHOR_LIE_SECONDS, 1.0, digits: 1)
      note(t("settings.anchor.auto_lie_note"))
      decimal("anchor.marker_seconds", t("settings.anchor.marker_seconds"), ::Config::Usecase::ANCHOR_MARKER_SECONDS, 1.0, digits: 1)
      note(t("settings.anchor.marker_note"))
      entry("anchor.tracking_system", t("settings.anchor.tracking_system"))
    end

    private def input_tab : Nil
      heading(t("settings.input.long_press_group"))
      check("input.long_press.enabled", t("settings.input.enabled"))
      choice("input.long_press.button", t("settings.input.button"), INPUT_BUTTONS, "input_button")
      choice("input.long_press.hands", t("settings.input.hands"), INPUT_HANDS, "input_hands")
      decimal("input.long_press.hold_seconds", t("settings.input.hold_seconds"), ::Config::Usecase::INPUT_HOLD_SECONDS, 0.5, digits: 1)
      check("input.long_press.haptics", t("settings.input.haptics"))
      note(t("settings.input.note"))
    end

    private def sleep_tab : Nil
      heading("OyasumiVR")
      check("sleep.oyasumivr.enabled", t("settings.sleep.oyasumivr_enabled"))
      spin("sleep.oyasumivr.poll_interval_s", t("settings.sleep.oyasumivr_interval"), 1, 60)
      note(t("settings.sleep.oyasumivr_status", {"status" => @hooks.oyasumivr_status.call}))
      note(t("settings.sleep.oyasumivr_note"))
    end

    private def notify_tab : Nil
      heading("XSOverlay")
      check("xsoverlay.enabled", t("settings.notify.xsoverlay_enabled"))
      spin("xsoverlay.port", t("settings.notify.xsoverlay_port"), 1, 65535)
      note(t("settings.notify.xsoverlay_note"))
    end

    private def general_tab : Nil
      note("KxSleepKeeper #{@version}")
      choice("language", t("settings.general.language"), LANGUAGES, "language")
      note(t("settings.general.language_note"))
      choice("log_level", t("settings.general.log_level"), LOG_LEVELS)

      heading(t("settings.general.update_group"))
      check("update.check_enabled", t("settings.general.update_check"))
      choice("update.channel", t("settings.general.update_channel"), UPDATE_CHANNELS, "update_channel")

      check("dashboard.enabled", t("settings.general.dashboard"))
      note(t("settings.general.dashboard_note"))
    end

    # 下書きを画面の値へ流し込む。
    private def load_draft : Nil
      @texts.clear
      @checks.clear
      @choices.clear
      @numbers.clear
      @moved.clear

      height = @draft.height
      @choices["height.mode"] = height.mode
      @numbers["height.settle_seconds"] = scaled(height.settle_seconds)
      @numbers["height.min_correction_m"] = scaled(height.min_correction_m)
      @numbers["height.max_correction_m"] = scaled(height.max_correction_m)

      anchor = @draft.anchor
      @checks["anchor.enabled"] = anchor.enabled
      @choices["anchor.mode"] = anchor.mode
      @checks["anchor.follow_sleep"] = anchor.follow_sleep
      @checks["anchor.auto_lie"] = anchor.auto_lie
      @numbers["anchor.lie_seconds"] = scaled(anchor.lie_seconds)
      @numbers["anchor.marker_seconds"] = scaled(anchor.marker_seconds)
      @texts["anchor.tracking_system"] = anchor.tracking_system

      long_press = @draft.input.long_press
      @checks["input.long_press.enabled"] = long_press.enabled
      @choices["input.long_press.button"] = long_press.button
      @choices["input.long_press.hands"] = long_press.hands
      @numbers["input.long_press.hold_seconds"] = scaled(long_press.hold_seconds)
      @checks["input.long_press.haptics"] = long_press.haptics

      @checks["sleep.oyasumivr.enabled"] = @draft.sleep.oyasumivr.enabled
      @numbers["sleep.oyasumivr.poll_interval_s"] = @draft.sleep.oyasumivr.poll_interval_s

      @checks["xsoverlay.enabled"] = @draft.xsoverlay.enabled
      @numbers["xsoverlay.port"] = @draft.xsoverlay.port

      @choices["language"] = @draft.language
      @choices["log_level"] = @draft.log_level
      @checks["update.check_enabled"] = @draft.update.check_enabled
      @choices["update.channel"] = @draft.update.channel
      @checks["dashboard.enabled"] = @draft.dashboard.enabled
    end

    # 画面の値から設定を組み立てる。画面に無い項目は下書きのものを引き継ぐ。
    private def collect : ::Config::Root
      root = @draft.dup_snapshot

      height = root.height
      height.mode = selected("height.mode", HEIGHT_MODES)
      height.settle_seconds = decimal_value("height.settle_seconds", height.settle_seconds)
      height.min_correction_m = decimal_value("height.min_correction_m", height.min_correction_m)
      height.max_correction_m = decimal_value("height.max_correction_m", height.max_correction_m)

      anchor = root.anchor
      anchor.enabled = checked?("anchor.enabled")
      anchor.mode = selected("anchor.mode", ANCHOR_MODES)
      anchor.follow_sleep = checked?("anchor.follow_sleep")
      anchor.auto_lie = checked?("anchor.auto_lie")
      anchor.lie_seconds = decimal_value("anchor.lie_seconds", anchor.lie_seconds)
      anchor.marker_seconds = decimal_value("anchor.marker_seconds", anchor.marker_seconds)
      anchor.tracking_system = trimmed("anchor.tracking_system")

      long_press = root.input.long_press
      long_press.enabled = checked?("input.long_press.enabled")
      long_press.button = selected("input.long_press.button", INPUT_BUTTONS)
      long_press.hands = selected("input.long_press.hands", INPUT_HANDS)
      long_press.hold_seconds = decimal_value("input.long_press.hold_seconds", long_press.hold_seconds)
      long_press.haptics = checked?("input.long_press.haptics")

      root.sleep.oyasumivr.enabled = checked?("sleep.oyasumivr.enabled")
      root.sleep.oyasumivr.poll_interval_s = number_value("sleep.oyasumivr.poll_interval_s")

      root.xsoverlay.enabled = checked?("xsoverlay.enabled")
      root.xsoverlay.port = number_value("xsoverlay.port")

      root.language = selected("language", LANGUAGES)
      root.log_level = selected("log_level", LOG_LEVELS)
      root.update.check_enabled = checked?("update.check_enabled")
      root.update.channel = selected("update.channel", UPDATE_CHANNELS)
      root.dashboard.enabled = checked?("dashboard.enabled")

      # SteamVR の登録と知らせ済みの版は、アプリが書き込む記録である。下書きの古い記録で上書きしない。
      root.steamvr = ::Config::SteamVRSection.from_json(@config.current.steamvr.to_json)
      root.update.notified_version = @config.current.update.notified_version
      root
    end
  end
end
