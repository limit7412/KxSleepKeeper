require "./overlaykit"
require "./models"

module Dashboard
  # 画面を描く。
  #
  # 描くだけで状態は持たない。同じ入力からは同じ画面ができる。
  # ページは 6 つある。状態のページと、設定のページ、使い方のページ、足の固定方向を決めるページ、ドライバのページ、
  # 更新のページ（view_settings.cr、view_guide.cr、view_direction.cr、view_driver.cr、view_update.cr）である。
  # 描くのと同時に、押せる場所の一覧を返す。押されたときの処理は usecase.cr が行う。
  class View
    WIDTH  = 1024
    HEIGHT =  640
    # 描く画素の倍率。座標は WIDTH と HEIGHT のまま、縦横 2 倍の画素で描く。
    # 等倍では、ダッシュボードで引き伸ばされた字の輪郭がにじむ。
    PIXEL_SCALE = 2

    # 色、字の大きさ、部品の形は、ライブラリ（ovr_overlaykit_cr）の既定のテーマから取る。
    THEME   = OvrOverlaykit::Theme.default
    WIDGETS = OvrOverlaykit::Widgets.new(THEME)

    BACKGROUND = THEME.roles.background
    TEXT       = THEME.roles.text
    MUTED      = THEME.roles.muted

    MARGIN       = THEME.components.margin
    TITLE_SIZE   = THEME.type.title
    HEADING_SIZE = THEME.type.heading
    BODY_SIZE    = THEME.type.body
    SMALL_SIZE   = THEME.type.small

    TITLE = "KxSleepKeeper"

    CARD_TOP =  84.0
    CARD_H   = 118.0
    CARD_GAP =  16.0

    BUTTON_TOP = CARD_TOP + CARD_H + 16.0
    BUTTON_H   = 56.0
    BUTTON_GAP = 12.0
    # ボタンの縁から字までの余白。
    BUTTON_PADDING = 10.0

    # ボタンを押した結末を出す行の中心。
    NOTICE_Y = BUTTON_TOP + BUTTON_H + 22.0

    RECENT_TOP = NOTICE_Y + 34.0
    ROW_H      = 52.0
    ROW_GAP    =  8.0

    # 記録の種類の欄の幅。
    LABEL_W = 110.0

    # 長い文字列を枠へ収めるとき、ここまでは字を小さくする。それでも収まらなければ末尾を「…」で切る。
    MIN_FIT_RATIO = 0.72

    # 文字は translate を通して引く。引くのは画面の枠の文言（見出し、記録が無いとき、設定のページの部品）だけである。
    def initialize(@translate : Proc(String, String))
    end

    # tab は設定のページで開くタブの名前である。無いか、その名前のタブが無ければ、先頭のタブを開く。
    # scroll は、そのタブの何枚目を出すか（0 から）、notice は下の帯へ出す文である。
    # inner は、設定のページの「中で送れる欄」の何行目から出すか（0 から）である。
    # confirm は、2 回押して行う操作（ドライバの取り外し、更新の適用）をいちど押したあとかを表す。
    def render(
      canvas : Canvas, snapshot : Snapshot, page : Page = Page::Status, tab : String? = nil,
      scroll : Int32 = 0, notice : String = "", inner : Int32 = 0, confirm : Bool = false,
    ) : Array(Hit)
      canvas.clear(BACKGROUND)
      # 設定のページを描かない画面では、前に描いた欄の様子を残さない。
      settings_page.forget
      hits = [] of Hit
      # 中身が無いのに設定や使い方のページを頼まれたら、状態のページを出す。戻るボタンしか無い画面になる。
      if page.settings? && !snapshot.settings.empty?
        draw_settings(canvas, snapshot, hits, tab, scroll, notice, inner)
      elsif page.guide? && !snapshot.guide.empty?
        draw_guide(canvas, snapshot, hits, tab)
      elsif page.direction? && (aim = snapshot.aim)
        draw_direction(canvas, aim, hits)
      elsif page.driver? && (panel = snapshot.driver)
        draw_driver(canvas, panel, hits, confirm)
      elsif page.update? && (update = snapshot.update)
        draw_update(canvas, update, hits, confirm)
      else
        header(canvas, snapshot, hits)
        cards(canvas, snapshot)
        buttons(canvas, snapshot, hits)
        band = snapshot.direction
        direction_band(canvas, band, snapshot.aim.nil?, hits) if band
        recent(canvas, snapshot, band ? RECENT_TOP + BAND_H + BAND_GAP : RECENT_TOP)
      end
      hits
    end

    private def color(tone : Tone) : Color
      WIDGETS.color(widget_tone(tone))
    end

    # 画面へ出す内容の良し悪しを、ライブラリの色分けへ割り当てる。
    private def widget_tone(tone : Tone) : OvrOverlaykit::Tone
      case tone
      in .ok?     then OvrOverlaykit::Tone::Ok
      in .warn?   then OvrOverlaykit::Tone::Warn
      in .ng?     then OvrOverlaykit::Tone::Ng
      in .muted?  then OvrOverlaykit::Tone::Muted
      in .accent? then OvrOverlaykit::Tone::Accent
      end
    end

    # 見出しの右端には、設定のページを開くボタンを置き、その左に使い方、ドライバ、更新のページを開くボタンを並べる。
    # 補足はさらに左へ寄せる。
    private def header(canvas : Canvas, snapshot : Snapshot, hits : Array(Hit)) : Nil
      canvas.text(MARGIN, 44.0, TITLE, TITLE_SIZE, TEXT, bold: true)
      right = WIDTH - MARGIN
      unless snapshot.settings.empty?
        header_button(canvas, hits, t("dashboard.settings.open"), ACTION_OPEN_SETTINGS, right)
        right -= HEADER_BUTTON_W + HEADER_BUTTON_GAP
      end
      unless snapshot.guide.empty?
        header_button(canvas, hits, t("dashboard.guide.open"), ACTION_OPEN_GUIDE, right)
        right -= HEADER_BUTTON_W + HEADER_BUTTON_GAP
      end
      if snapshot.driver
        header_button(canvas, hits, t("dashboard.driver.open"), ACTION_OPEN_DRIVER, right)
        right -= HEADER_BUTTON_W + HEADER_BUTTON_GAP
      end
      if update = snapshot.update
        # 進められる更新がある間は目立たせる。VR の中ではトレイのバルーンが見えない。
        header_button(canvas, hits, t("dashboard.update.open"), ACTION_OPEN_UPDATE, right, primary: update.attention)
        right -= HEADER_BUTTON_W + HEADER_BUTTON_GAP
      end
      return if snapshot.note.empty?

      canvas.text(right, 44.0, snapshot.note, SMALL_SIZE, MUTED, align: Align::Right)
    end

    # 札を横に並べ、幅を等分する。
    private def cards(canvas : Canvas, snapshot : Snapshot) : Nil
      count = snapshot.cards.size
      return if count == 0

      width = (WIDTH - MARGIN * 2 - CARD_GAP * (count - 1)) / count
      snapshot.cards.each_with_index do |card, index|
        x = MARGIN + (width + CARD_GAP) * index
        inner = width - 36.0
        WIDGETS.panel(canvas, x, CARD_TOP, width, CARD_H)
        canvas.text(x + 18.0, CARD_TOP + 26.0, fit(canvas, card.title, SMALL_SIZE, inner)[0], SMALL_SIZE, MUTED)
        text, size = fit(canvas, card.value, HEADING_SIZE, inner)
        canvas.text(x + 18.0, CARD_TOP + 60.0, text, size, color(card.tone), bold: true)
        next if card.detail.empty?

        detail, detail_size = fit(canvas, card.detail, SMALL_SIZE, inner)
        canvas.text(x + 18.0, CARD_TOP + 94.0, detail, detail_size, MUTED)
      end
    end

    # ボタンを横に並べ、幅を等分する。押した結末はその下に出す。
    private def buttons(canvas : Canvas, snapshot : Snapshot, hits : Array(Hit)) : Nil
      count = snapshot.buttons.size
      unless count == 0
        width = (WIDTH - MARGIN * 2 - BUTTON_GAP * (count - 1)) / count
        snapshot.buttons.each_with_index do |button, index|
          x = MARGIN + (width + BUTTON_GAP) * index
          # 字はボタンの幅へ収める。並べる数が増えると、長い文言は既定の大きさでは入らない。
          label, size = fit(canvas, button.label, BODY_SIZE, width - BUTTON_PADDING * 2)
          WIDGETS.button(
            canvas, x, BUTTON_TOP, width, BUTTON_H, label,
            enabled: button.enabled, primary: button.primary, size: size)
          hits << Hit.new(x, BUTTON_TOP, width, BUTTON_H, button.action) if button.enabled
        end
      end
      return if snapshot.notice.empty?

      text, size = fit(canvas, snapshot.notice, SMALL_SIZE, WIDTH - MARGIN * 2.0)
      canvas.text(MARGIN, NOTICE_Y, text, size, MUTED)
    end

    # heading_y は見出しの中心である。足の固定方向の帯を出すときは、その分だけ下げる。
    private def recent(canvas : Canvas, snapshot : Snapshot, heading_y : Float64 = RECENT_TOP) : Nil
      canvas.text(MARGIN, heading_y, @translate.call("dashboard.recent.title"), HEADING_SIZE, TEXT, bold: true)

      top = heading_y + 28.0
      if snapshot.rows.empty?
        WIDGETS.panel(canvas, MARGIN, top, WIDTH - MARGIN * 2, ROW_H)
        canvas.text(MARGIN + 18.0, top + ROW_H / 2, @translate.call("dashboard.recent.empty"), BODY_SIZE, MUTED)
        return
      end

      text_left = MARGIN + 100.0 + LABEL_W + 16.0
      snapshot.rows.first(visible_rows(top)).each_with_index do |row, index|
        y = top + index * (ROW_H + ROW_GAP)
        WIDGETS.panel(canvas, MARGIN, y, WIDTH - MARGIN * 2, ROW_H)
        canvas.text(MARGIN + 18.0, y + ROW_H / 2, row.at.to_s("%H:%M"), BODY_SIZE, MUTED)
        label, label_size = fit(canvas, row.label, BODY_SIZE, LABEL_W)
        canvas.text(MARGIN + 100.0, y + ROW_H / 2, label, label_size, color(row.label_tone))
        text, size = fit(canvas, row.text, BODY_SIZE, WIDTH - MARGIN - text_left - 18.0)
        canvas.text(text_left, y + ROW_H / 2, text, size, TEXT)
      end
    end

    # 枠に入り切る行の数。
    def visible_rows(top : Float64 = RECENT_TOP + 28.0) : Int32
      ((HEIGHT - MARGIN - top + ROW_GAP) / (ROW_H + ROW_GAP)).floor.to_i
    end

    # 文字列を幅へ収める。まず字を小さくし、それでも収まらなければ末尾を「…」で切る。
    # 出す文字列はどれもこのアプリが組み立てた短いものなので、1 字ずつ削って測り直す。
    private def fit(canvas : Canvas, text : String, size : Float64, width : Float64) : {String, Float64}
      measured = canvas.text_width(text, size)
      return {text, size} if measured <= width

      shrunk = Math.max(size * width / measured, size * MIN_FIT_RATIO)
      return {text, shrunk} if canvas.text_width(text, shrunk) <= width

      chars = text.chars
      while chars.size > 1
        chars.pop
        candidate = "#{chars.join}…"
        return {candidate, shrunk} if canvas.text_width(candidate, shrunk) <= width
      end
      {"…", shrunk}
    end
  end
end

require "./view_settings"
require "./view_guide"
require "./view_direction"
require "./view_driver"
require "./view_update"
