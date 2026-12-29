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
  # 境目の値と待つ長さは、睡眠中の 1 晩の記録に合わせてある。
  # 傾きの中央値は、立っているとき 8 度、座っているとき 31 度、寝ているとき 79 度だった。
  # 根拠は 1 人の 1 晩ぶんだけなので、記録が増えたら決め直す。
  class Posture
    # 頭と腰の水平距離がこれ以上あり、傾きが LYING_TILT 以上なら、横になっていると見る。
    # ドライバが向きを信じ始める距離（anchor_core.hpp の kFarMeters）と同じ値にしてある。
    # これより近いと、固定しても補正が満足に掛からない。
    LYING_DISTANCE = 0.40
    # 鉛直からの傾き（度）。これ以上なら横になっている。
    # 座った姿勢（31 度）と寝た姿勢（79 度）のほぼ中間に置いてある。
    LYING_TILT = 55.0
    # これ以下なら起きている。あいだの傾きでは、前の判定を保つ。
    # ベッドの上で上体を少し起こしただけで解除と固定を繰り返さないためである。
    UPRIGHT_TILT = 40.0
    # 起き上がってから解除するまでに待つ長さ。
    #
    # 寝返りなどで上体が立つ形は、記録では 5 秒ほど続いた。3 秒では、睡眠中にそれで 2 回解除されていた。
    RISE_AFTER = 10.seconds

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

    # いま横になった形が見えていれば、待つ長さを過ぎていなくても、寝たと確定する。
    #
    # 確定を知らせないので、これをきっかけに固定は起きない。
    # 横になってから固定するまでの間に利用者が手で解除したとき、その解除を待ち時間の後で取り消さないために呼ぶ。
    # 次に固定するのは、起き上がって横になり直したときである。
    def settle : Nil
      @pose = Pose::Lying if @seen.lying?
    end

    # 体の位置を 1 つ渡す。確定した姿勢が替わったら、替わった先を返す。替わらなければ nil を返す。
    #
    # 位置が読めない間は、確定した姿勢を保つ。トラッキングを失っただけで解除しないためである。
    def step(body : Body, lie_after : Time::Span, now : Time::Instant = Time.instant) : Pose?
      # 位置が読めなかった直後は、見えていた姿勢が無い。あいだの傾きで戻ってきたときは、確定した姿勢を保つ。
      # 保たないと、横になって固定した後にトラッキングが途切れ、上体を少し起こした形で戻っただけで、起きたと見てしまう。
      seen = Posture.classify(body, @seen.unknown? ? @pose : @seen)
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
