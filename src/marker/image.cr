module Marker
  # 矢印の画像を作る。
  #
  # 図形は角丸の板 1 枚と矢印 1 本だけなので、描画のライブラリを通さずに画素を直接埋める。
  # Windows の描画先に依らないので、Linux の単体テストで中身を確かめられる。
  module Image
    WIDTH  = 128
    HEIGHT = 384

    # 色は 1 色で、濃さだけを変える。
    RED   =  90_u8
    GREEN = 169_u8
    BLUE  = 255_u8

    PANEL_ALPHA  = 0.25
    STROKE_ALPHA = 0.95

    PANEL_INSET  =  4.0
    PANEL_RADIUS = 18.0
    BORDER       =  3.0
    # 矢印の線の太さの半分。
    HALF_STROKE = 7.0
    # 矢印の先。画像の上が、板の上（矢印の向く先）になる。
    TIP_X      =  64.0
    TIP_Y      =  56.0
    TAIL_Y     = 328.0
    HEAD_DROP  =  46.0
    HEAD_REACH =  30.0

    # 1 画素を縦横この数に分けて数える。図形の縁をなめらかにする。
    SAMPLES = 3

    # 光の線の画像。細長い 1 色の帯で、先へ向かって薄くなる。
    BEAM_WIDTH  =      8
    BEAM_HEIGHT =    512
    BEAM_RED    =  76_u8
    BEAM_GREEN  = 195_u8
    BEAM_BLUE   = 138_u8

    @@beam : Bytes? = nil

    # RGBA の画素を、上の行から順に返す。画像の上が線の先である。返した画素は書き換えないこと。
    def self.beam : Bytes
      @@beam ||= begin
        pixels = Bytes.new(BEAM_WIDTH * BEAM_HEIGHT * 4)
        BEAM_HEIGHT.times do |row|
          # 手元（下）は濃く、先（上）は薄くする。
          alpha = (60.0 + 195.0 * (row + 1) / BEAM_HEIGHT).round.to_u8
          BEAM_WIDTH.times do |column|
            offset = (row * BEAM_WIDTH + column) * 4
            pixels[offset] = BEAM_RED
            pixels[offset + 1] = BEAM_GREEN
            pixels[offset + 2] = BEAM_BLUE
            pixels[offset + 3] = alpha
          end
        end
        pixels
      end
    end

    @@arrow : Bytes? = nil

    # RGBA の画素を、上の行から順に返す。色は透明度を掛ける前の値である。
    #
    # 画像は変わらないので、1 回だけ作って使い回す。返した画素は書き換えないこと。
    def self.arrow : Bytes
      @@arrow ||= render
    end

    private def self.render : Bytes
      pixels = Bytes.new(WIDTH * HEIGHT * 4)
      HEIGHT.times do |row|
        WIDTH.times do |column|
          total = 0.0
          SAMPLES.times do |sy|
            SAMPLES.times do |sx|
              total += alpha_at(column + (sx + 0.5) / SAMPLES, row + (sy + 0.5) / SAMPLES)
            end
          end
          offset = (row * WIDTH + column) * 4
          pixels[offset] = RED
          pixels[offset + 1] = GREEN
          pixels[offset + 2] = BLUE
          pixels[offset + 3] = (total / (SAMPLES * SAMPLES) * 255.0).round.clamp(0.0, 255.0).to_u8
        end
      end
      pixels
    end

    # 点 (x, y) の濃さ。
    private def self.alpha_at(x : Float64, y : Float64) : Float64
      return STROKE_ALPHA if on_arrow?(x, y)

      distance = panel_distance(x, y)
      return 0.0 if distance > 0.0
      distance > -BORDER ? STROKE_ALPHA : PANEL_ALPHA
    end

    private def self.on_arrow?(x : Float64, y : Float64) : Bool
      segment_distance(x, y, TIP_X, TIP_Y, TIP_X, TAIL_Y) <= HALF_STROKE ||
        segment_distance(x, y, TIP_X, TIP_Y, TIP_X - HEAD_REACH, TIP_Y + HEAD_DROP) <= HALF_STROKE ||
        segment_distance(x, y, TIP_X, TIP_Y, TIP_X + HEAD_REACH, TIP_Y + HEAD_DROP) <= HALF_STROKE
    end

    # 角丸の板の縁までの距離。内側が負である。
    private def self.panel_distance(x : Float64, y : Float64) : Float64
      half_w = WIDTH / 2.0 - PANEL_INSET - PANEL_RADIUS
      half_h = HEIGHT / 2.0 - PANEL_INSET - PANEL_RADIUS
      dx = (x - WIDTH / 2.0).abs - half_w
      dy = (y - HEIGHT / 2.0).abs - half_h
      outside = Math.hypot(Math.max(dx, 0.0), Math.max(dy, 0.0))
      inside = Math.min(Math.max(dx, dy), 0.0)
      outside + inside - PANEL_RADIUS
    end

    # 点から線分までの距離。
    private def self.segment_distance(x : Float64, y : Float64, x1 : Float64, y1 : Float64, x2 : Float64, y2 : Float64) : Float64
      vx = x2 - x1
      vy = y2 - y1
      length2 = vx * vx + vy * vy
      t = length2 > 0.0 ? (((x - x1) * vx + (y - y1) * vy) / length2).clamp(0.0, 1.0) : 0.0
      Math.hypot(x - (x1 + vx * t), y - (y1 + vy * t))
    end
  end
end
