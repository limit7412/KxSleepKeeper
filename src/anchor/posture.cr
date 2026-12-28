require "./models"

module Anchor
  # 体の姿勢。
  enum Pose
    # 決められない。頭か腰の位置が読めていない。
    Unknown
    # 起きている。立っているか、座っている。
    Upright
    # 横になっている。
    Lying
  end

  # 頭と腰の位置から、横になっているかを判定する。
  #
  # 高さでは判定しない。プレイスペースを上下に動かして使う人がおり、床からの高さが当てにならない。
  # 代わりに、頭から腰への向きの傾きを見る。起きていれば腰は頭のほぼ真下にあり、寝ていれば横にある。
  #
  # 境目の値と、起き上がりを待つ長さは仮の値である。実機の記録を見て決め直す。
  class Posture
    # 頭と腰の水平距離がこれ以上あり、傾きが LYING_TILT 以上なら、横になっていると見る。
    # ドライバが向きを信じ始める距離（anchor_core.hpp の kFarMeters）と同じ値にしてある。
    # これより近いと、固定しても補正が満足に掛からない。
    LYING_DISTANCE = 0.40
    # 鉛直からの傾き（度）。これ以上なら横になっている。
    LYING_TILT = 60.0
    # これ以下なら起きている。あいだの傾きでは、前の判定を保つ。
    # ベッドの上で上体を少し起こしただけで解除と固定を繰り返さないためである。
    UPRIGHT_TILT = 40.0
    # 起き上がってから解除するまでに待つ長さ。寝返りの途中で一瞬だけ上体が立つ形を除く。
    RISE_AFTER = 3.seconds

    # 待つ長さを過ぎて確定した姿勢。
    getter pose : Pose = Pose::Unknown

    def initialize
      # いま見えている姿勢と、それが続いている始まり。
      @seen = Pose::Unknown
      @since = nil.as(Time::Instant?)
    end

    # 判定をやり直す。自動の固定を切ったときに呼ぶ。
    def reset : Nil
      @pose = Pose::Unknown
      @seen = Pose::Unknown
      @since = nil
    end

    # 体の位置を 1 つ渡す。確定した姿勢が替わったら、替わった先を返す。替わらなければ nil を返す。
    #
    # 位置が読めない間は、確定した姿勢を保つ。トラッキングを失っただけで解除しないためである。
    def step(body : Body, lie_after : Time::Span, now : Time::Instant = Time.instant) : Pose?
      seen = Posture.classify(body, @seen)
      if seen.unknown?
        @seen = seen
        @since = nil
        return nil
      end

      unless seen == @seen
        @seen = seen
        @since = now
      end
      return nil if seen == @pose

      since = @since || now
      wait = seen.lying? ? lie_after : RISE_AFTER
      return nil if now - since < wait

      @pose = seen
    end

    # その時点の位置だけから姿勢を決める。あいだの傾きでは previous を保つ。
    def self.classify(body : Body, previous : Pose = Pose::Unknown) : Pose
      head = body.head
      hips = body.hips
      return Pose::Unknown unless head && hips && head.finite? && hips.finite?

      distance = Math.hypot(hips.x - head.x, hips.z - head.z)
      tilt = Math.atan2(distance, (hips.y - head.y).abs) * 180.0 / Math::PI
      if tilt >= LYING_TILT && distance >= LYING_DISTANCE
        Pose::Lying
      elsif tilt <= UPRIGHT_TILT
        Pose::Upright
      elsif previous.unknown?
        # 最初に見えたのがあいだの傾きなら、起きているほうへ倒す。固定しないほうが害が小さい。
        Pose::Upright
      else
        previous
      end
    end

    # スタンディング空間での、頭から足を見た水平の向き（ラジアン）。+Z を 0 とし、+Y 軸まわりの回転で増える。
    # ドライバの heading（anchor_core.hpp）と同じ測り方である。
    #
    # 足が読めていれば頭から足へ、無ければ頭から腰へ測る。2 点が近すぎて決められなければ nil を返す。
    def self.heading(body : Body) : Float64?
      head = body.head
      to = body.feet || body.hips
      return nil unless head && to && head.finite? && to.finite?
      return nil unless Math.hypot(to.x - head.x, to.z - head.z) >= LYING_DISTANCE

      Math.atan2(to.x - head.x, to.z - head.z)
    end
  end
end
