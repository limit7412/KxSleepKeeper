require "../config/models"
require "../config/usecase"
require "./models"

module Dashboard
  # 使い方のページの中身。
  #
  # 操作の方法を、VR 空間での見え方を描いた図と、短い文で案内する。
  # 文と図は、いまの設定に合わせて作る。長押しのボタンや秒数は設定で変えられるので、
  # 決まった内容を出すと、設定を変えた利用者に違う操作を教えることになる。
  # 読むのは保存してある設定で、設定のページで編集している途中の値ではない。動作に反映されているのは保存した値である。
  #
  # ここは内容を決めるだけで、図と文の描き方は view_guide.cr が持つ。
  class Guide
    TAB_ANCHOR = "guide.anchor"
    TAB_HEIGHT = "guide.height"

    def initialize(@translate : Proc(String, Hash(String, String), String))
    end

    # 画面に並べるタブ。
    def tabs(root : ::Config::Root) : Array(GuideTab)
      [anchor(root), height(root)]
    end

    private def t(key : String, vars = {} of String => String) : String
      @translate.call(key, vars)
    end

    # 足の向きの固定。無効にしている間は、有効にする場所だけを案内し、図に操作を描かない。
    private def anchor(root : ::Config::Root) : GuideTab
      label = t("guide.tab.anchor")
      unless root.anchor.enabled
        return GuideTab.new(TAB_ANCHOR, label, GuideFigure::Anchor, [t("guide.anchor.disabled")])
      end

      press = root.input.long_press
      hands = hands_of(press)
      marker = root.anchor.marker_seconds > 0
      lines = [press.enabled ? t("guide.anchor.hold.#{hands}", hold_vars(press)) : t("guide.anchor.hold_disabled")]
      lines << t("guide.anchor.haptics") if press.haptics
      lines << t("guide.anchor.marker", {"seconds" => number(root.anchor.marker_seconds)}) if marker
      lines << t("guide.anchor.follow_sleep") if root.anchor.follow_sleep && root.sleep.oyasumivr.enabled
      lines << t("guide.anchor.auto_lie", {"seconds" => number(root.anchor.lie_seconds)}) if root.anchor.auto_lie && root.anchor.mode != "freeze"
      # 体を横にしている間だけ補正するのは、向きだけを固定する方式である。
      # 完全固定は体勢を見ずに姿勢を止めるので、起き上がっても固定が続く。
      lines << t(root.anchor.mode == "freeze" ? "guide.anchor.freeze" : "guide.anchor.lying")

      GuideTab.new(
        TAB_ANCHOR, label, GuideFigure::Anchor, lines,
        captions: [press.enabled ? t("guide.figure.hold", hold_vars(press)) : "", marker ? t("guide.figure.marker") : ""],
        left: press.enabled && hands != "right",
        right: press.enabled && hands != "left",
        marker: marker,
      )
    end

    # 長押しで押す手。設定に知らない名前が入っていたときは、動作と同じく両手として扱う（main.cr の long_press_settings）。
    private def hands_of(press : ::Config::LongPressSection) : String
      ::Config::Usecase::INPUT_HANDS.includes?(press.hands) ? press.hands : "both"
    end

    # 長押しのボタンと秒数。知らないボタンの名前は、動作と同じく A として扱う。
    private def hold_vars(press : ::Config::LongPressSection) : Hash(String, String)
      button = ::Config::Usecase::INPUT_BUTTONS.includes?(press.button) ? press.button : "a"
      {"button" => t("settings.choice.input_button.#{button}"), "seconds" => number(press.hold_seconds)}
    end

    private def height(root : ::Config::Root) : GuideTab
      mode = ::Config::Usecase::HEIGHT_MODES.includes?(root.height.mode) ? root.height.mode : "observe"
      lines = [t("guide.height.mode.#{mode}")]
      lines << t("guide.height.sleep_only") if mode == "restore" && root.sleep.oyasumivr.enabled
      lines << t("guide.height.remember")
      lines << t("guide.height.restore")

      GuideTab.new(
        TAB_HEIGHT, t("guide.tab.height"), GuideFigure::Height, lines,
        captions: [t("guide.figure.shifted"), t("guide.figure.restore")],
      )
    end

    # 秒数を文に入れる形へ直す。2.0 は「2」、2.5 は「2.5」と書く。
    private def number(value : Float64) : String
      rounded = value.round(1)
      rounded == rounded.to_i ? rounded.to_i.to_s : rounded.to_s
    end
  end
end
