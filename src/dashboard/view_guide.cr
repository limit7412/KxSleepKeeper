require "./overlaykit"
require "./models"

module Dashboard
  # 使い方のページ。View の続きである。
  #
  # 上にタブが並び、左に VR 空間での見え方を描いた図、右に短い文を置く。
  # 何を出すかは guide.cr が決める。押せるのは、戻るボタンとタブだけである。
  #
  # 図は、寝ている人を斜め上から見た線画である。描画先が持つ線、円弧、角丸の四角だけで描く。
  # 画像を持たないので、色はテーマに従い、文字は言語に従う。
  # 図の中の印の意味は、図の下の凡例に書く。図に文字を重ねると、線と重なって読みにくい。
  class View
    GUIDE_TAB_GAP = 6.0
    # 図の枠。タブの下から画面の下端までを使う。
    GUIDE_FIGURE_W = 452.0
    GUIDE_GAP      =  24.0
    # 文の行の高さと、文と文の間。
    GUIDE_LINE_H   = 30.0
    GUIDE_LINE_GAP = 16.0
    # 文の頭に付ける点の大きさ。
    GUIDE_DOT = 8.0

    # 図の 1 メートルを何画素で描くか。
    GUIDE_SCALE = 132.0
    # 図の下に並べる凡例の、1 行の高さ。
    GUIDE_LEGEND_H = 28.0

    ACCENT = THEME.roles.accent
    LINE   = THEME.roles.line

    # 使い方のページを描く。tab は開くタブの名前で、無いか、その名前のタブが無ければ、先頭のタブを開く。
    private def draw_guide(canvas : Canvas, snapshot : Snapshot, hits : Array(Hit), tab : String?) : Nil
      canvas.text(MARGIN, 44.0, t("dashboard.guide.title"), TITLE_SIZE, TEXT, bold: true)
      header_button(canvas, hits, t("dashboard.guide.close"), ACTION_CLOSE_GUIDE)

      tabs = snapshot.guide
      current = tabs.find { |candidate| candidate.key == tab } || tabs.first
      guide_tabs(canvas, hits, tabs, current)

      top = SETTING_TOP
      height = HEIGHT - MARGIN - top
      WIDGETS.panel(canvas, MARGIN, top, GUIDE_FIGURE_W, height)
      canvas.clip(MARGIN, top, GUIDE_FIGURE_W, height) do
        guide_figure(canvas, current, MARGIN, top, GUIDE_FIGURE_W, height)
      end

      left = MARGIN + GUIDE_FIGURE_W + GUIDE_GAP
      guide_lines(canvas, current.lines, left, top + 8.0, WIDTH - MARGIN - left, HEIGHT - MARGIN)
    end

    # タブを横に並べ、幅を等分する。
    private def guide_tabs(canvas : Canvas, hits : Array(Hit), tabs : Array(GuideTab), current : GuideTab) : Nil
      width = (WIDTH - MARGIN * 2 - GUIDE_TAB_GAP * (tabs.size - 1)) / tabs.size
      tabs.each_with_index do |tab, index|
        x = MARGIN + (width + GUIDE_TAB_GAP) * index
        WIDGETS.tab(canvas, x, TAB_TOP, width, TAB_H, tab.label, tab.key == current.key)
        hits << Hit.new(x, TAB_TOP, width, TAB_H, OvrOverlaykit::Action.tab(tab.key))
      end
    end

    # 文を上から並べる。幅に収まらない文は折り返し、下端を越える行は描かない。
    private def guide_lines(
      canvas : Canvas, lines : Array(String), x : Float64, top : Float64, width : Float64, bottom : Float64,
    ) : Nil
      indent = GUIDE_DOT + 12.0
      y = top
      lines.each do |line|
        wrapped = OvrOverlaykit::Text.wrap(canvas, line, BODY_SIZE, width - indent)
        break if y + GUIDE_LINE_H * wrapped.size > bottom

        canvas.fill_rect(x, y + (GUIDE_LINE_H - GUIDE_DOT) / 2, GUIDE_DOT, GUIDE_DOT, ACCENT, radius: GUIDE_DOT / 2)
        wrapped.each_with_index do |part, number|
          canvas.text(x + indent, y + GUIDE_LINE_H * (number + 0.5), part, BODY_SIZE, TEXT)
        end
        y += GUIDE_LINE_H * wrapped.size + GUIDE_LINE_GAP
      end
    end

    # 図の中の点を、画面の位置へ直す。
    #
    # 図の空間は、x が頭から足への向き、y が体の右手の側、z が上で、単位はメートルである。
    # 斜め上から見下ろした形に、平行に投影する。遠近は付けない。線だけの図では、平行のほうが形を読み取りやすい。
    private struct GuideProjection
      def initialize(@origin_x : Float64, @origin_y : Float64, @scale : Float64)
      end

      def at(x : Float64, y : Float64, z : Float64 = 0.0) : {Float64, Float64}
        {
          @origin_x + @scale * (x * 0.62 - y * 0.70),
          @origin_y + @scale * (x * 0.50 + y * 0.36 - z * 0.85),
        }
      end
    end

    # 図の中の位置。
    private alias GuidePoint = {Float64, Float64, Float64}

    # 床の範囲。x は頭の先から足の先まで、y は体の左右である。
    GUIDE_FLOOR_X = {-0.3, 2.6}
    GUIDE_FLOOR_Y = {-0.9, 0.9}
    # ベッドの長さ、幅の半分、上の面の高さ。
    GUIDE_BED_LENGTH = 2.1
    GUIDE_BED_HALF   = 0.5
    GUIDE_BED_Z      = 0.3
    # 寝ている人の体の高さ。
    GUIDE_BODY_Z = 0.42
    # ずれた床を、元の床からどれだけ下に描くか。
    GUIDE_SHIFT = 0.5

    private def guide_figure(canvas : Canvas, tab : GuideTab, x : Float64, y : Float64, width : Float64, height : Float64) : Nil
      legend_top = y + height - GUIDE_LEGEND_H * 2 - 14.0
      case tab.figure
      in .anchor?
        projection = GuideProjection.new(x + 132.0, y + 160.0, GUIDE_SCALE)
        guide_floor(canvas, projection)
        guide_bed(canvas, projection)
        guide_marker(canvas, projection) if tab.marker
        guide_person(canvas, projection)
        guide_controllers(canvas, projection, tab)
        guide_anchor_legend(canvas, tab, x + 20.0, legend_top)
      in .height?
        projection = GuideProjection.new(x + 132.0, y + 136.0, GUIDE_SCALE)
        guide_floor(canvas, projection)
        guide_shifted_floor(canvas, projection)
        guide_bed(canvas, projection)
        guide_person(canvas, projection)
        guide_height_legend(canvas, tab, x + 20.0, legend_top)
      end
    end

    private def guide_segment(
      canvas : Canvas, projection : GuideProjection, from : GuidePoint, to : GuidePoint, color : Color, width : Float64 = 2.0,
    ) : Nil
      x1, y1 = projection.at(*from)
      x2, y2 = projection.at(*to)
      canvas.line(x1, y1, x2, y2, color, width)
    end

    # 点を順につなぎ、最後の点から最初の点へ戻る。
    private def guide_loop(
      canvas : Canvas, projection : GuideProjection, points : Array(GuidePoint), color : Color, width : Float64 = 2.0,
    ) : Nil
      points.each_with_index do |point, index|
        guide_segment(canvas, projection, point, points[(index + 1) % points.size], color, width)
      end
    end

    # 床の四隅。z は床の高さである。
    private def guide_floor_corners(z : Float64) : Array(GuidePoint)
      near, far = GUIDE_FLOOR_X
      left, right = GUIDE_FLOOR_Y
      [{near, left, z}, {far, left, z}, {far, right, z}, {near, right, z}] of GuidePoint
    end

    # 床。格子で描く。
    private def guide_floor(canvas : Canvas, projection : GuideProjection) : Nil
      near, far = GUIDE_FLOOR_X
      left, right = GUIDE_FLOOR_Y
      (0..5).each do |step|
        along = near + (far - near) * step / 5
        guide_segment(canvas, projection, {along, left, 0.0}, {along, right, 0.0}, LINE, 1.0)
      end
      (0..3).each do |step|
        across = left + (right - left) * step / 3
        guide_segment(canvas, projection, {near, across, 0.0}, {far, across, 0.0}, LINE, 1.0)
      end
    end

    # ベッド。上の面と、手前に見える 2 つの側面を描く。
    private def guide_bed(canvas : Canvas, projection : GuideProjection) : Nil
      top = GUIDE_BED_Z
      length = GUIDE_BED_LENGTH
      half = GUIDE_BED_HALF
      guide_loop(canvas, projection, [{0.0, -half, top}, {length, -half, top}, {length, half, top}, {0.0, half, top}], MUTED)
      [{0.0, half}, {length, half}, {length, -half}].each do |corner|
        guide_segment(canvas, projection, {corner[0], corner[1], top}, {corner[0], corner[1], 0.0}, MUTED)
      end
      guide_segment(canvas, projection, {0.0, half, 0.0}, {length, half, 0.0}, MUTED)
      guide_segment(canvas, projection, {length, half, 0.0}, {length, -half, 0.0}, MUTED)
    end

    # 寝ている人。頭、胴、両腕、両脚を線で描く。
    private def guide_person(canvas : Canvas, projection : GuideProjection) : Nil
      z = GUIDE_BODY_Z
      head_x, head_y = projection.at(0.24, 0.0, z)
      canvas.arc(head_x, head_y, GUIDE_SCALE * 0.12, 0.0, Math::PI * 2, TEXT, 4.0)
      guide_segment(canvas, projection, {0.40, 0.0, z}, {1.05, 0.0, z}, TEXT, 5.0)
      [-1.0, 1.0].each do |side|
        guide_segment(canvas, projection, {0.46, 0.0, z}, {0.56, side * 0.22, z}, TEXT, 4.0)
        guide_segment(canvas, projection, {0.56, side * 0.22, z}, guide_hand(side), TEXT, 4.0)
        guide_segment(canvas, projection, {1.05, 0.0, z}, {1.86, side * 0.15, z}, TEXT, 5.0)
      end
    end

    # 手の位置。side は -1 が左手、1 が右手である。
    private def guide_hand(side : Float64) : GuidePoint
      {0.98, side * 0.38, GUIDE_BODY_Z}
    end

    GUIDE_CONTROLLER_R = 12.0

    # 手に持ったコントローラー。長押しで押すほうを強調の色で塗って輪で囲み、押さないほうは枠だけにする。
    private def guide_controllers(canvas : Canvas, projection : GuideProjection, tab : GuideTab) : Nil
      {-1.0 => tab.left, 1.0 => tab.right}.each do |side, pressed|
        x, y = projection.at(*guide_hand(side))
        guide_controller(canvas, x, y, pressed)
      end
    end

    private def guide_controller(canvas : Canvas, x : Float64, y : Float64, pressed : Bool, radius : Float64 = GUIDE_CONTROLLER_R) : Nil
      canvas.fill_rect(x - radius, y - radius, radius * 2, radius * 2, pressed ? ACCENT : THEME.roles.panel, radius: radius)
      if pressed
        canvas.arc(x, y, radius + 7.0, 0.0, Math::PI * 2, ACCENT, 2.0)
      else
        canvas.arc(x, y, radius, 0.0, Math::PI * 2, MUTED, 2.0)
      end
    end

    # 体の上の矢印。腰から足へ向けた板を、体の上に浮かせて置く（marker/usecase.cr と同じ置き方）。
    private def guide_marker(canvas : Canvas, projection : GuideProjection) : Nil
      z = GUIDE_BED_Z + 0.6
      guide_loop(canvas, projection, [{1.0, -0.2, z}, {2.2, -0.2, z}, {2.2, 0.2, z}, {1.0, 0.2, z}], ACCENT)
      guide_segment(canvas, projection, {1.12, 0.0, z}, {2.12, 0.0, z}, ACCENT, 4.0)
      guide_segment(canvas, projection, {2.12, 0.0, z}, {1.9, -0.15, z}, ACCENT, 4.0)
      guide_segment(canvas, projection, {2.12, 0.0, z}, {1.9, 0.15, z}, ACCENT, 4.0)
    end

    # ずれた床と、戻す向き。
    #
    # トラッキングを失って戻ると、床が元の高さから上下にずれることがある。
    # ずれた床を元の床の下に枠で描き、元の高さへ戻す向きを、手前の角に立てた矢印で示す。
    private def guide_shifted_floor(canvas : Canvas, projection : GuideProjection) : Nil
      guide_loop(canvas, projection, guide_floor_corners(-GUIDE_SHIFT), THEME.roles.warn)

      corner_x = GUIDE_FLOOR_X[1]
      corner_y = GUIDE_FLOOR_Y[1]
      guide_segment(canvas, projection, {corner_x, corner_y, -GUIDE_SHIFT}, {corner_x, corner_y, -0.04}, ACCENT, 4.0)
      tip_x, tip_y = projection.at(corner_x, corner_y, -0.02)
      canvas.line(tip_x, tip_y, tip_x - 10.0, tip_y + 14.0, ACCENT, 4.0)
      canvas.line(tip_x, tip_y, tip_x + 10.0, tip_y + 14.0, ACCENT, 4.0)
    end

    # 足の向きの固定の図の凡例。長押しするコントローラーの印と、矢印の印を説明する。
    private def guide_anchor_legend(canvas : Canvas, tab : GuideTab, x : Float64, top : Float64) : Nil
      hold = tab.captions[0]? || ""
      marker = tab.captions[1]? || ""
      y = top + GUIDE_LEGEND_H / 2
      unless hold.empty?
        guide_controller(canvas, x + 12.0, y, true, 7.0)
        guide_legend_text(canvas, hold, x, y)
        y += GUIDE_LEGEND_H
      end
      return if marker.empty?

      canvas.line(x + 2.0, y, x + 22.0, y, ACCENT, 3.0)
      canvas.line(x + 22.0, y, x + 15.0, y - 6.0, ACCENT, 3.0)
      canvas.line(x + 22.0, y, x + 15.0, y + 6.0, ACCENT, 3.0)
      guide_legend_text(canvas, marker, x, y)
    end

    # 高さの保護の図の凡例。ずれた床の枠と、戻す向きの矢印を説明する。
    private def guide_height_legend(canvas : Canvas, tab : GuideTab, x : Float64, top : Float64) : Nil
      shifted = tab.captions[0]? || ""
      restore = tab.captions[1]? || ""
      y = top + GUIDE_LEGEND_H / 2
      unless shifted.empty?
        canvas.stroke_rect(x + 2.0, y - 6.0, 20.0, 12.0, THEME.roles.warn, radius: 2.0)
        guide_legend_text(canvas, shifted, x, y)
        y += GUIDE_LEGEND_H
      end
      return if restore.empty?

      canvas.line(x + 12.0, y + 9.0, x + 12.0, y - 9.0, ACCENT, 3.0)
      canvas.line(x + 12.0, y - 9.0, x + 6.0, y - 2.0, ACCENT, 3.0)
      canvas.line(x + 12.0, y - 9.0, x + 18.0, y - 2.0, ACCENT, 3.0)
      guide_legend_text(canvas, restore, x, y)
    end

    # 凡例の文。印の右に置き、図の枠に収まらなければ字を小さくする。
    private def guide_legend_text(canvas : Canvas, text : String, x : Float64, y : Float64) : Nil
      fitted, size = fit(canvas, text, SMALL_SIZE, GUIDE_FIGURE_W - 40.0 - 36.0)
      canvas.text(x + 36.0, y, fitted, size, TEXT)
    end
  end
end
