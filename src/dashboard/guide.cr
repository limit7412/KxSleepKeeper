require "../config/models"
require "../config/usecase"
require "./models"

module Dashboard
  # 使い方のページの中身。
  #
  # 操作の方法を、いまの設定に合わせた文で並べる。長押しのボタンや秒数は設定で変えられるので、
  # 決まった文を出すと、設定を変えた利用者に違う操作を教えることになる。
  # 読むのは保存してある設定で、設定のページで編集している途中の値ではない。動作に反映されているのは保存した値である。
  #
  # 並べ方は設定のページと同じ部品（見出しと説明の行）に任せるので、行の一覧を作るだけで済む。
  class Guide
    TAB_ANCHOR = "guide.anchor"
    TAB_HEIGHT = "guide.height"
    TAB_SCREEN = "guide.screen"

    def initialize(@translate : Proc(String, Hash(String, String), String))
    end

    # 画面に並べるタブ。
    def tabs(root : ::Config::Root) : Array(SettingsTab)
      [
        SettingsTab.new(TAB_ANCHOR, t("guide.tab.anchor"), anchor(root)),
        SettingsTab.new(TAB_HEIGHT, t("guide.tab.height"), height(root)),
        SettingsTab.new(TAB_SCREEN, t("guide.tab.screen"), screen),
      ]
    end

    private def t(key : String, vars = {} of String => String) : String
      @translate.call(key, vars)
    end

    private def heading(label : String) : Setting
      Setting.new("", label, SettingKind::Heading)
    end

    private def note(text : String) : Setting
      Setting.new("", text, SettingKind::Note)
    end

    # 足の向きの固定。無効にしている間は、有効にする場所だけを案内する。
    private def anchor(root : ::Config::Root) : Array(Setting)
      return [heading(t("guide.anchor.toggle")), note(t("guide.anchor.disabled"))] unless root.anchor.enabled

      press = root.input.long_press
      sleep_follow = root.anchor.follow_sleep && root.sleep.oyasumivr.enabled
      rows = [heading(t("guide.anchor.toggle"))]
      rows << note(press.enabled ? hold(press) : t("guide.anchor.hold_disabled"))
      rows << note(t("guide.anchor.buttons"))
      rows << note(t("guide.anchor.follow_sleep")) if sleep_follow

      rows << heading(t("guide.anchor.result"))
      rows << note(t("guide.anchor.haptics")) if press.haptics
      if root.anchor.marker_seconds > 0
        rows << note(t("guide.anchor.marker", {"seconds" => number(root.anchor.marker_seconds)}))
      end
      rows << note(t("guide.anchor.notice"))
      rows << note(t("guide.anchor.lying"))
      rows
    end

    # 長押しの操作を、設定のボタン、手、秒数で書く。
    #
    # 設定に知らない名前が入っていたときは、動作と同じく A と両手として扱う（main.cr の long_press_settings）。
    private def hold(press : ::Config::LongPressSection) : String
      button = ::Config::Usecase::INPUT_BUTTONS.includes?(press.button) ? press.button : "a"
      hands = ::Config::Usecase::INPUT_HANDS.includes?(press.hands) ? press.hands : "both"
      t("guide.anchor.hold.#{hands}", {
        "button"  => t("settings.choice.input_button.#{button}"),
        "seconds" => number(press.hold_seconds),
      })
    end

    private def height(root : ::Config::Root) : Array(Setting)
      rows = [heading(t("guide.height.auto"))]
      mode = ::Config::Usecase::HEIGHT_MODES.includes?(root.height.mode) ? root.height.mode : "observe"
      rows << note(t("guide.height.mode.#{mode}"))
      rows << note(t("guide.height.sleep_only")) if mode == "restore" && root.sleep.oyasumivr.enabled

      rows << heading(t("guide.height.manual"))
      rows << note(t("guide.height.remember"))
      rows << note(t("guide.height.restore"))
      rows << note(t("guide.height.where"))
      rows
    end

    private def screen : Array(Setting)
      [
        heading(t("guide.screen.status")),
        note(t("guide.screen.status_note")),
        heading(t("guide.screen.settings")),
        note(t("guide.screen.settings_save")),
        note(t("guide.screen.settings_number")),
        note(t("guide.screen.settings_back")),
      ]
    end

    # 秒数を文に入れる形へ直す。2.0 は「2」、2.5 は「2.5」と書く。
    private def number(value : Float64) : String
      rounded = value.round(1)
      rounded == rounded.to_i ? rounded.to_i.to_s : rounded.to_s
    end
  end
end
