require "./overlaykit"
require "./models"
require "./presenter"

module Dashboard
  # 更新のページ。View の続きである。
  #
  # 並べ方はドライバのページと同じにする。左に状態と情報、右に注記を置き、下に確認と、次に進める操作のボタンを並べる。
  # 適用は 2 回押して行う。本体が起動し直すので、1 回目でボタンの字を替え、押し間違いで止まらないようにする。
  class View
    # confirm は、適用をいちど押したあとか。真の間は、もう一度押すと起動し直すことをボタンに出す。
    private def draw_update(canvas : Canvas, panel : UpdatePanel, hits : Array(Hit), confirm : Bool) : Nil
      canvas.text(MARGIN, 44.0, t("dashboard.update.title"), TITLE_SIZE, TEXT, bold: true)
      header_button(canvas, hits, t("dashboard.update.close"), ACTION_CLOSE_UPDATE)

      bottom = HEIGHT - MARGIN - DRIVER_BUTTON_H
      # ボタンの上に、結末を出す 1 行を取る。
      notice_y = bottom - 22.0
      height = notice_y - 20.0 - DRIVER_TOP

      update_state(canvas, panel, MARGIN, DRIVER_TOP, DRIVER_STATE_W, height)

      left = MARGIN + DRIVER_STATE_W + DRIVER_GAP
      driver_notes(canvas, panel.notes, left, DRIVER_TOP + 8.0, WIDTH - MARGIN - left, DRIVER_TOP + height)

      unless panel.notice.empty?
        text, size = fit(canvas, panel.notice, SMALL_SIZE, WIDTH - MARGIN * 2.0)
        canvas.text(MARGIN, notice_y, text, size, MUTED)
      end

      half = (WIDTH - MARGIN * 2 - BUTTON_GAP) / 2
      driver_button(canvas, hits, MARGIN, bottom, half, panel.check_label, Presenter::ACTION_UPDATE_CHECK, panel.can_check)
      next_label = confirm && panel.restarts && panel.can_next ? t("dashboard.update.apply_confirm") : panel.next_label
      driver_button(
        canvas, hits, MARGIN + half + BUTTON_GAP, bottom, half, next_label, panel.next_action, panel.can_next, primary: true)
    end

    # 状態と、その下の情報。
    private def update_state(canvas : Canvas, panel : UpdatePanel, x : Float64, y : Float64, width : Float64, height : Float64) : Nil
      WIDGETS.panel(canvas, x, y, width, height)
      inner = width - 36.0
      canvas.text(x + 18.0, y + 26.0, fit(canvas, t("dashboard.update.state_title"), SMALL_SIZE, inner)[0], SMALL_SIZE, MUTED)
      value, value_size = fit(canvas, panel.value, TITLE_SIZE * 1.2, inner)
      canvas.text(x + 18.0, y + 68.0, value, value_size, color(panel.tone), bold: true)

      line_y = y + 106.0
      OvrOverlaykit::Text.wrap(canvas, panel.detail, SMALL_SIZE, inner).each do |line|
        canvas.text(x + 18.0, line_y + DRIVER_LINE_H / 2, line, SMALL_SIZE, TEXT)
        line_y += DRIVER_LINE_H
      end

      # 情報は枠の下へ寄せる。
      line_y = y + height - 14.0 - panel.lines.size * DRIVER_LINE_H
      panel.lines.each do |line|
        text, size = fit(canvas, line, SMALL_SIZE, inner)
        canvas.text(x + 18.0, line_y + DRIVER_LINE_H / 2, text, size, MUTED)
        line_y += DRIVER_LINE_H
      end
    end
  end
end
