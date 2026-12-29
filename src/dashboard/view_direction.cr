require "./overlaykit"
require "./models"
require "./presenter"

module Dashboard
  # 足の固定方向の帯と、向きを決めるページ。View の続きである。
  #
  # 帯は状態のページに出し、保存してある向きと「自動で固定」の入と切を見せる。
  # 向きを決めるページは、左に上から見た体の図、右に向きを動かすボタンを置く。
  # 向きは VR 空間でコントローラーを向けて決めるのを主にし、画面のボタンは微調整に使う。
  #
  # 図は真上から見下ろした向きで描く。画面の右がスタンディング空間の +X、画面の下が +Z である。
  # 向き（度）は +Z を 0、+X の側を正とするので、0 の矢印は下を指し、正の向きは上から見て左回りに進む。
  class View
    # 状態のページの帯。ボタンを押した結末の行の下に置く。
    BAND_TOP = NOTICE_Y + 18.0
    BAND_H   = 92.0
    BAND_GAP = 14.0
    # 帯の左の小さな図の半径。
    BAND_RING = 30.0
    # 帯の右に並べるボタン。
    BAND_BUTTON_W   = 208.0
    BAND_BUTTON_H   =  48.0
    BAND_BUTTON_GAP =  12.0

    # 向きを決めるページの、図の枠。
    AIM_TOP      =  80.0
    AIM_FIGURE_W = 452.0
    AIM_GAP      =  24.0
    # 図の 1 メートルを何画素で描くか。頭から足まで 1.6 メートルあっても輪の中に収まる。
    AIM_SCALE = 115.0
    # 目盛りの輪の半径。
    AIM_RING = 200.0
    # 目盛りを刻む間隔（度）。
    AIM_TICK = 30
    # 右の欄の部品の高さ。
    AIM_VALUE_H  = 120.0
    AIM_BUTTON_H =  54.0
    AIM_ROW_GAP  =  12.0
    # 注記の行の高さ。
    AIM_NOTE_LINE_H = 26.0

    # 状態のページの帯を描く。locked が真なら、向きを決めるページを開くボタンを押せなくする。
    private def direction_band(canvas : Canvas, band : DirectionBand, locked : Bool, hits : Array(Hit)) : Nil
      width = WIDTH - MARGIN * 2
      WIDGETS.panel(canvas, MARGIN, BAND_TOP, width, BAND_H)

      ring_x = MARGIN + 18.0 + BAND_RING
      ring_y = BAND_TOP + BAND_H / 2
      canvas.arc(ring_x, ring_y, BAND_RING, 0.0, Math::PI * 2, LINE, 2.0)
      if degrees = band.degrees
        aim_arrow(canvas, ring_x, ring_y, degrees, BAND_RING - 6.0, 4.0, 9.0)
      else
        canvas.text(ring_x, ring_y, "?", HEADING_SIZE, MUTED, bold: true, align: Align::Center)
      end

      buttons_w = BAND_BUTTON_W * 2 + BAND_BUTTON_GAP
      button_x = MARGIN + width - 18.0 - buttons_w
      button_y = BAND_TOP + (BAND_H - BAND_BUTTON_H) / 2
      text_x = ring_x + BAND_RING + 18.0
      text_w = button_x - 16.0 - text_x

      canvas.text(text_x, BAND_TOP + 20.0, fit(canvas, band.title, SMALL_SIZE, text_w)[0], SMALL_SIZE, MUTED)
      value, value_size = fit(canvas, band.value, HEADING_SIZE, text_w)
      canvas.text(text_x, BAND_TOP + 47.0, value, value_size, color(band.tone), bold: true)
      detail, detail_size = fit(canvas, band.detail, SMALL_SIZE, text_w)
      canvas.text(text_x, BAND_TOP + 74.0, detail, detail_size, MUTED)

      # 入のときは塗って、働いていることを見分けられるようにする。
      WIDGETS.button(canvas, button_x, button_y, BAND_BUTTON_W, BAND_BUTTON_H, band.auto_label, primary: band.auto_on, size: SMALL_SIZE)
      hits << Hit.new(button_x, button_y, BAND_BUTTON_W, BAND_BUTTON_H, Presenter::ACTION_AUTO_LIE)

      set_x = button_x + BAND_BUTTON_W + BAND_BUTTON_GAP
      WIDGETS.button(canvas, set_x, button_y, BAND_BUTTON_W, BAND_BUTTON_H, band.set_label, enabled: !locked, size: SMALL_SIZE)
      hits << Hit.new(set_x, button_y, BAND_BUTTON_W, BAND_BUTTON_H, ACTION_OPEN_DIRECTION) unless locked
    end

    # 向きを決めるページを描く。
    private def draw_direction(canvas : Canvas, aim : AimPage, hits : Array(Hit)) : Nil
      canvas.text(MARGIN, 44.0, t("dashboard.aim.title"), TITLE_SIZE, TEXT, bold: true)
      header_button(canvas, hits, t("dashboard.aim.close"), ACTION_CLOSE_DIRECTION)

      height = HEIGHT - MARGIN - AIM_TOP
      WIDGETS.panel(canvas, MARGIN, AIM_TOP, AIM_FIGURE_W, height)
      canvas.clip(MARGIN, AIM_TOP, AIM_FIGURE_W, height) do
        aim_figure(canvas, aim, MARGIN, AIM_TOP, AIM_FIGURE_W, height)
      end

      left = MARGIN + AIM_FIGURE_W + AIM_GAP
      width = WIDTH - MARGIN - left
      aim_value(canvas, aim, left, AIM_TOP, width)

      # いちばん上に、VR 空間で決める操作を置く。画面のボタンは、その後の微調整に使う。
      half = (width - BUTTON_GAP) / 2
      y = AIM_TOP + AIM_VALUE_H + AIM_ROW_GAP
      aim_button(canvas, hits, left, y, width, aim.steer_label, Presenter::ACTION_AIM_STEER, primary: aim.steering)

      y += AIM_BUTTON_H + AIM_ROW_GAP
      aim_button(canvas, hits, left, y, width, t("dashboard.aim.fit"), Presenter::ACTION_AIM_FIT, enabled: aim.can_fit)

      y += AIM_BUTTON_H + AIM_ROW_GAP
      aim_button(canvas, hits, left, y, half, t("dashboard.aim.left"), Presenter::ACTION_AIM_LEFT)
      aim_button(canvas, hits, left + half + BUTTON_GAP, y, half, t("dashboard.aim.right"), Presenter::ACTION_AIM_RIGHT)

      bottom = HEIGHT - MARGIN - AIM_BUTTON_H
      aim_note(canvas, t("dashboard.aim.note"), left, y + AIM_BUTTON_H + AIM_ROW_GAP, width, bottom - AIM_ROW_GAP)

      aim_button(canvas, hits, left, bottom, half, t("dashboard.aim.reset"), Presenter::ACTION_AIM_RESET, enabled: aim.dirty)
      aim_button(
        canvas, hits, left + half + BUTTON_GAP, bottom, half, t("dashboard.aim.save"), Presenter::ACTION_AIM_SAVE,
        enabled: aim.dirty, primary: true)
    end

    # 押せないボタンは、押せる場所へ入れない。
    private def aim_button(
      canvas : Canvas, hits : Array(Hit), x : Float64, y : Float64, width : Float64, label : String, action : String,
      enabled : Bool = true, primary : Bool = false,
    ) : Nil
      WIDGETS.button(canvas, x, y, width, AIM_BUTTON_H, label, enabled: enabled, primary: primary)
      hits << Hit.new(x, y, width, AIM_BUTTON_H, action) if enabled
    end

    # 決めようとしている向きの値と、保存してあるかどうか。
    private def aim_value(canvas : Canvas, aim : AimPage, x : Float64, y : Float64, width : Float64) : Nil
      WIDGETS.panel(canvas, x, y, width, AIM_VALUE_H)
      inner = width - 36.0
      canvas.text(x + 18.0, y + 24.0, fit(canvas, t("dashboard.aim.value_title"), SMALL_SIZE, inner)[0], SMALL_SIZE, MUTED)
      canvas.text(x + 18.0, y + 62.0, "#{aim.value}°", TITLE_SIZE * 1.4, TEXT, bold: true)
      detail, size = fit(canvas, aim.detail, SMALL_SIZE, inner)
      canvas.text(x + 18.0, y + 100.0, detail, size, color(aim.tone))
    end

    # 注記を折り返して並べる。下端を越える行は描かない。
    private def aim_note(canvas : Canvas, text : String, x : Float64, top : Float64, width : Float64, bottom : Float64) : Nil
      y = top
      OvrOverlaykit::Text.wrap(canvas, text, SMALL_SIZE, width).each do |line|
        break if y + AIM_NOTE_LINE_H > bottom

        canvas.text(x, y + AIM_NOTE_LINE_H / 2, line, SMALL_SIZE, MUTED)
        y += AIM_NOTE_LINE_H
      end
    end

    # 上から見た図。頭を真ん中に置き、目盛りの輪、体、決めようとしている向きの矢印を描く。
    private def aim_figure(canvas : Canvas, aim : AimPage, x : Float64, y : Float64, width : Float64, height : Float64) : Nil
      cx = x + width / 2
      cy = y + height / 2 + 10.0
      canvas.text(x + 18.0, y + 24.0, fit(canvas, t("dashboard.aim.figure_caption"), SMALL_SIZE, width - 36.0)[0], SMALL_SIZE, MUTED)

      canvas.arc(cx, cy, AIM_RING, 0.0, Math::PI * 2, LINE, 2.0)
      (0...360).step(AIM_TICK) do |tick|
        dx, dy = View.aim_vector(tick.to_f)
        canvas.line(cx + dx * (AIM_RING - 10.0), cy + dy * (AIM_RING - 10.0), cx + dx * AIM_RING, cy + dy * AIM_RING, LINE, 2.0)
      end

      aim_body(canvas, aim, cx, cy)
      aim_arrow(canvas, cx, cy, aim.degrees, AIM_RING - 14.0, 6.0, 18.0)
      # 頭は矢印の根元に重ねて描く。向きは頭を軸に回る。
      canvas.fill_rect(cx - 16.0, cy - 16.0, 32.0, 32.0, BACKGROUND, radius: 16.0)
      canvas.arc(cx, cy, 16.0, 0.0, Math::PI * 2, TEXT, 4.0)
    end

    # 頭から腰、腰から足を線でつなぐ。読めない部位は描かない。
    private def aim_body(canvas : Canvas, aim : AimPage, cx : Float64, cy : Float64) : Nil
      hips = aim.hips.try { |point| aim_point(point, cx, cy) }
      feet = aim.feet.try { |point| aim_point(point, cx, cy) }
      unless hips || feet
        canvas.text(cx, cy + AIM_RING + 28.0, t("dashboard.aim.no_body"), SMALL_SIZE, MUTED, align: Align::Center)
        return
      end

      from = {cx, cy}
      {hips, feet}.each do |point|
        next unless point

        canvas.line(from[0], from[1], point[0], point[1], MUTED, 10.0)
        canvas.fill_rect(point[0] - 9.0, point[1] - 9.0, 18.0, 18.0, MUTED, radius: 9.0)
        from = point
      end
    end

    # 頭から見た位置（メートル）を、図の中の位置へ直す。輪の外へ出る位置は、輪の内側へ寄せる。
    private def aim_point(point : {Float64, Float64}, cx : Float64, cy : Float64) : {Float64, Float64}
      dx = point[0] * AIM_SCALE
      dy = point[1] * AIM_SCALE
      distance = Math.hypot(dx, dy)
      limit = AIM_RING - 24.0
      if distance > limit
        dx *= limit / distance
        dy *= limit / distance
      end
      {cx + dx, cy + dy}
    end

    # 向きの矢印。length は根元から先までの長さ、head は矢じりの大きさである。
    private def aim_arrow(
      canvas : Canvas, cx : Float64, cy : Float64, degrees : Float64, length : Float64, width : Float64, head : Float64,
    ) : Nil
      dx, dy = View.aim_vector(degrees)
      tip_x = cx + dx * length
      tip_y = cy + dy * length
      canvas.line(cx, cy, tip_x, tip_y, ACCENT, width)
      # 矢じりは、先から斜め後ろへ 2 本引く。
      {-1.0, 1.0}.each do |side|
        back_x = -dx * 0.8 + -dy * 0.6 * side
        back_y = -dy * 0.8 + dx * 0.6 * side
        canvas.line(tip_x, tip_y, tip_x + back_x * head, tip_y + back_y * head, ACCENT, width)
      end
    end

    # 向き（度）を、画面の上での単位の向きへ直す。0 は下、90 は右を指す。
    def self.aim_vector(degrees : Float64) : {Float64, Float64}
      radians = degrees * Math::PI / 180.0
      {Math.sin(radians), Math.cos(radians)}
    end
  end
end
