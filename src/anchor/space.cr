module Anchor
  # スタンディング空間と、生のトラッキング空間のあいだの向きの違い。
  #
  # 固定方向はスタンディング空間で覚える。プレイスペースの中での向きであり、利用者が画面で見て決めるものだからである。
  # 一方、ドライバが姿勢を受け取るのは、基準位置を掛ける前の生のトラッキング空間である。
  # 2 つの空間は、鉛直軸まわりの回転と平行移動だけが違う。向きを渡すには、その回転の角度が要る。
  module Space
    # 軸の水平の成分がこれより短いと、その軸から向きを決めない。
    MIN_HORIZONTAL = 0.3

    # 同じ機器の同じ時点の姿勢を 2 つの空間で読んだものから、向きの違いを求める。
    #
    # 返すのは「生のトラッキング空間での向き − スタンディング空間での向き」（ラジアン）である。
    # 行列は機器から空間への変換（3 行 4 列、行優先）で、列が機器の軸の向きを表す。
    # 3 本の軸のうち、いちばん水平に寝ている軸で測る。鉛直に近い軸は、わずかな傾きで向きが大きく振れる。
    # どの値かが数でなければ nil を返す。
    def self.yaw_offset(standing : StaticArray(Float32, 12), raw : StaticArray(Float32, 12)) : Float64?
      return nil unless standing.all?(&.finite?) && raw.all?(&.finite?)

      best = nil.as({Float64, Float64}?)
      3.times do |axis|
        sx, sz = standing[axis].to_f64, standing[8 + axis].to_f64
        rx, rz = raw[axis].to_f64, raw[8 + axis].to_f64
        length = Math.min(Math.hypot(sx, sz), Math.hypot(rx, rz))
        next unless length >= MIN_HORIZONTAL
        next if best && best[0] >= length
        best = {length, Math.atan2(rx, rz) - Math.atan2(sx, sz)}
      end
      best.try { |found| wrap(found[1]) }
    end

    # 角度を (-π, π] へ畳む。
    def self.wrap(angle : Float64) : Float64
      return 0.0 unless angle.finite?
      wrapped = angle % (2.0 * Math::PI)
      wrapped -= 2.0 * Math::PI if wrapped > Math::PI
      wrapped
    end
  end
end
