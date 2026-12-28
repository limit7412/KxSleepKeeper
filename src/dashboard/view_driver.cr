require "./overlaykit"
require "./models"
require "./presenter"

module Dashboard
  # ドライバのページ。View の続きである。
  #
  # 左に状態と情報、右に注記を置き、下に取り外しと導入のボタンを並べる。
  # 取り外しは 2 回押して行う。1 回目でボタンの字を替え、押し間違いで登録が外れないようにする。
  class View
    DRIVER_TOP      =  80.0
    DRIVER_STATE_W  = 452.0
    DRIVER_GAP      =  24.0
    DRIVER_BUTTON_H =  60.0
    DRIVER_LINE_H   =  26.0
    # 注記どうしの間。
    DRIVER_NOTE_GAP = 14.0

    # confirm は、取り外しをいちど押したあとか。真の間は、もう一度押すと取り外すことをボタンに出す。
    private def draw_driver(canvas : Canvas, panel : DriverPanel, hits : Array(Hit), confirm : Bool) : Nil
      canvas.text(MARGIN, 44.0, t("dashboard.driver.title"), TITLE_SIZE, TEXT, bold: true)
      header_button(canvas, hits, t("dashboard.driver.close"), ACTION_CLOSE_DRIVER)

      bottom = HEIGHT - MARGIN - DRIVER_BUTTON_H
      # ボタンの上に、結末を出す 1 行を取る。
      notice_y = bottom - 22.0
      height = notice_y - 20.0 - DRIVER_TOP

      driver_state(canvas, panel, MARGIN, DRIVER_TOP, DRIVER_STATE_W, height)

      left = MARGIN + DRIVER_STATE_W + DRIVER_GAP
      driver_notes(canvas, panel.notes, left, DRIVER_TOP + 8.0, WIDTH - MARGIN - left, DRIVER_TOP + height)

      unless panel.notice.empty?
        text, size = fit(canvas, panel.notice, SMALL_SIZE, WIDTH - MARGIN * 2.0)
        canvas.text(MARGIN, notice_y, text, size, MUTED)
      end

      half = (WIDTH - MARGIN * 2 - BUTTON_GAP) / 2
      remove_label = confirm && panel.can_remove ? t("dashboard.driver.remove_confirm") : panel.remove_label
      driver_button(canvas, hits, MARGIN, bottom, half, remove_label, Presenter::ACTION_DRIVER_REMOVE, panel.can_remove)
      driver_button(
        canvas, hits, MARGIN + half + BUTTON_GAP, bottom, half, panel.install_label,
        Presenter::ACTION_DRIVER_INSTALL, panel.can_install, primary: true)
    end

    # 押せないボタンは、押せる場所へ入れない。
    private def driver_button(
      canvas : Canvas, hits : Array(Hit), x : Float64, y : Float64, width : Float64, label : String, action : String,
      enabled : Bool, primary : Bool = false,
    ) : Nil
      WIDGETS.button(canvas, x, y, width, DRIVER_BUTTON_H, label, enabled: enabled, primary: primary && enabled)
      hits << Hit.new(x, y, width, DRIVER_BUTTON_H, action) if enabled
    end

    # 状態と、その下の情報。
    private def driver_state(canvas : Canvas, panel : DriverPanel, x : Float64, y : Float64, width : Float64, height : Float64) : Nil
      WIDGETS.panel(canvas, x, y, width, height)
      inner = width - 36.0
      canvas.text(x + 18.0, y + 26.0, fit(canvas, t("dashboard.driver.state_title"), SMALL_SIZE, inner)[0], SMALL_SIZE, MUTED)
      value, value_size = fit(canvas, panel.value, TITLE_SIZE * 1.2, inner)
      canvas.text(x + 18.0, y + 68.0, value, value_size, color(panel.tone), bold: true)

      line_y = y + 106.0
      OvrOverlaykit::Text.wrap(canvas, panel.detail, SMALL_SIZE, inner).each do |line|
        canvas.text(x + 18.0, line_y + DRIVER_LINE_H / 2, line, SMALL_SIZE, TEXT)
        line_y += DRIVER_LINE_H
      end

      # 情報は枠の下へ寄せる。フォルダのパスは長いので、折り返して全部を出す。
      wrapped = panel.lines.flat_map { |line| OvrOverlaykit::Text.wrap(canvas, line, SMALL_SIZE, inner) }
      line_y = y + height - 14.0 - wrapped.size * DRIVER_LINE_H
      wrapped.each do |line|
        canvas.text(x + 18.0, line_y + DRIVER_LINE_H / 2, line, SMALL_SIZE, MUTED)
        line_y += DRIVER_LINE_H
      end
    end

    # 注記を折り返して並べる。下端を越える行は描かない。
    private def driver_notes(canvas : Canvas, notes : Array(String), x : Float64, top : Float64, width : Float64, bottom : Float64) : Nil
      y = top
      notes.each do |note|
        OvrOverlaykit::Text.wrap(canvas, note, SMALL_SIZE, width).each do |line|
          return if y + DRIVER_LINE_H > bottom

          canvas.text(x, y + DRIVER_LINE_H / 2, line, SMALL_SIZE, MUTED)
          y += DRIVER_LINE_H
        end
        y += DRIVER_NOTE_GAP
      end
    end
  end
end
