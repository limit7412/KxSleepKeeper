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

    # 上の札。どの機能にも関わる状態を、低い札で横に並べる。
    CARD_TOP = 76.0
    CARD_H   = 64.0

    # 機能ごとの区画。見出しの下に、状態の枠、（あれば）足の固定方向の帯、ボタンを縦に積む。
    # 区画は横に並べ、どれも同じ高さにする。
    SECTION_GAP = 16.0
    # 区画の見出しの中心。
    SECTION_HEAD_Y = CARD_TOP + CARD_H + 26.0
    SECTION_TOP    = SECTION_HEAD_Y + 18.0
    SECTION_H      = 212.0
    # 区画の中で積む部品の間隔。
    SECTION_ROW_GAP = 10.0
    # 状態の枠の高さ。
    STATE_H = 64.0
    # 状態と添える 1 行を上下に分けるとき、枠の中心からずらす量。
    STACK_OFFSET = 13.0

    BUTTON_GAP = 10.0
    # ボタンの縁から字までの余白。
    BUTTON_PADDING = 10.0
    # 帯を持たない区画は、ボタンをこの段数に分けて並べる。帯を持つ区画は 1 段にする。
    BUTTON_ROWS = 2
    # 帯が区画のボタンの段へ足すボタンの数（「自動で固定」と、向きを決めるページを開くボタン）。
    BAND_BUTTONS = 2

    # ボタンを押した結末を出す行の中心。
    NOTICE_Y = SECTION_TOP + SECTION_H + 18.0

    RECENT_TOP = NOTICE_Y + 32.0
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
        sections(canvas, snapshot, hits)
        notice(canvas, snapshot)
        recent(canvas, snapshot)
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

    # 札を横に並べる。見出しの下に状態を置き、添える 1 行は右へ寄せる。
    # 札と区画が同じ数なら、札の幅を下の区画にそろえる。違えば等分する。
    private def cards(canvas : Canvas, snapshot : Snapshot) : Nil
      count = snapshot.cards.size
      return if count == 0

      weights = count == snapshot.sections.size ? snapshot.sections.map { |section| button_columns(section) } : Array.new(count, 1)
      snapshot.cards.zip(columns(weights)) do |card, column|
        x, width = column
        WIDGETS.panel(canvas, x, CARD_TOP, width, CARD_H)
        canvas.text(x + 18.0, CARD_TOP + 20.0, fit(canvas, card.title, SMALL_SIZE, width - 36.0)[0], SMALL_SIZE, MUTED)
        state_line(canvas, card, x, CARD_TOP + 44.0, width)
      end
    end

    # 状態を左に、添える 1 行を右に、同じ高さで描く。y は字の中心である。
    #
    # stack が真なら、添える 1 行が右に収まらないとき、状態の下へ回す。上下に余白のある枠で使う。
    private def state_line(canvas : Canvas, card : Card, x : Float64, y : Float64, width : Float64, stack : Bool = false) : Nil
      inner = width - 36.0
      value, size = fit(canvas, card.value, HEADING_SIZE, inner)
      if card.detail.empty?
        canvas.text(x + 18.0, y, value, size, color(card.tone), bold: true)
        return
      end

      room = inner - canvas.text_width(value, size) - 16.0
      if stack && canvas.text_width(card.detail, SMALL_SIZE) > room
        canvas.text(x + 18.0, y - STACK_OFFSET, value, size, color(card.tone), bold: true)
        detail, detail_size = fit(canvas, card.detail, SMALL_SIZE, inner)
        canvas.text(x + 18.0, y + STACK_OFFSET, detail, detail_size, MUTED)
        return
      end

      canvas.text(x + 18.0, y, value, size, color(card.tone), bold: true)
      return if room <= 0.0

      detail, detail_size = fit(canvas, card.detail, SMALL_SIZE, room)
      canvas.text(x + width - 18.0, y, detail, detail_size, MUTED, align: Align::Right)
    end

    # 区画を横に並べる。幅はボタンの列の数で分ける。等分すると、ボタンを 3 つ並べる区画で文言が収まらない。
    private def sections(canvas : Canvas, snapshot : Snapshot, hits : Array(Hit)) : Nil
      weights = snapshot.sections.map { |section| button_columns(section) }
      snapshot.sections.zip(columns(weights)) do |section, column|
        section(canvas, section, column[0], column[1], snapshot.aim.nil?, hits)
      end
    end

    # 画面の幅を横に分け、それぞれの左端と幅を返す。weights は、それぞれに並べるボタンの列の数である。
    # ボタン 1 つの幅がどれも同じになるように分ける。
    private def columns(weights : Array(Int32)) : Array({Float64, Float64})
      room = WIDTH - MARGIN * 2 - SECTION_GAP * (weights.size - 1)
      unit = (room - BUTTON_GAP * weights.sum { |weight| weight - 1 }) / weights.sum
      x = MARGIN
      weights.map do |weight|
        width = unit * weight + BUTTON_GAP * (weight - 1)
        left = x
        x += width + SECTION_GAP
        {left, width}
      end
    end

    # 区画のボタンの列の数。帯を持つ区画は、帯の 2 つのボタンを足して 1 段に並べる。
    private def button_columns(section : Section) : Int32
      count = section.direction ? section.buttons.size + BAND_BUTTONS : (section.buttons.size / BUTTON_ROWS).ceil.to_i
      Math.max(count, 1)
    end

    # 区画 1 つを描く。locked が真なら、向きを決めるページを開くボタンを押せなくする。
    private def section(canvas : Canvas, section : Section, x : Float64, width : Float64, locked : Bool, hits : Array(Hit)) : Nil
      card = section.card
      canvas.text(x, SECTION_HEAD_Y, fit(canvas, card.title, HEADING_SIZE, width)[0], HEADING_SIZE, TEXT, bold: true)

      top = SECTION_TOP
      WIDGETS.panel(canvas, x, top, width, STATE_H)
      state_line(canvas, card, x, top + STATE_H / 2, width, stack: true)
      top += STATE_H + SECTION_ROW_GAP

      buttons = section.buttons
      rows = BUTTON_ROWS
      columns = button_columns(section)
      if band = section.direction
        direction_band(canvas, band, x, top, width)
        top += BAND_H + SECTION_ROW_GAP
        buttons += [
          # 入のときは塗って、働いていることを見分けられるようにする。
          Button.new(band.auto_label, Presenter::ACTION_AUTO_LIE, primary: band.auto_on),
          Button.new(band.set_label, ACTION_OPEN_DIRECTION, enabled: !locked),
        ]
        rows = 1
      end
      button_grid(canvas, buttons, x, top, width, SECTION_TOP + SECTION_H - top, rows, columns, hits)
    end

    # ボタンを rows 段、columns 列に分け、枠（x、top、width、height）を等分して並べる。
    private def button_grid(
      canvas : Canvas, buttons : Array(Button), x : Float64, top : Float64, width : Float64, height : Float64,
      rows : Int32, columns : Int32, hits : Array(Hit),
    ) : Nil
      button_w = (width - BUTTON_GAP * (columns - 1)) / columns
      button_h = (height - BUTTON_GAP * (rows - 1)) / rows
      buttons.each_with_index do |button, index|
        bx = x + (button_w + BUTTON_GAP) * (index % columns)
        by = top + (button_h + BUTTON_GAP) * (index // columns)
        # 字はボタンの幅へ収める。並べる数が多い段では、長い文言は既定の大きさでは入らない。
        label, size = fit(canvas, button.label, BODY_SIZE, button_w - BUTTON_PADDING * 2)
        WIDGETS.button(canvas, bx, by, button_w, button_h, label, enabled: button.enabled, primary: button.primary, size: size)
        hits << Hit.new(bx, by, button_w, button_h, button.action) if button.enabled
      end
    end

    # ボタンを押した結末を、区画の下に出す。
    private def notice(canvas : Canvas, snapshot : Snapshot) : Nil
      return if snapshot.notice.empty?

      text, size = fit(canvas, snapshot.notice, SMALL_SIZE, WIDTH - MARGIN * 2.0)
      canvas.text(MARGIN, NOTICE_Y, text, size, MUTED)
    end

    private def recent(canvas : Canvas, snapshot : Snapshot) : Nil
      heading_y = RECENT_TOP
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
