require "log"
require "./models"
require "./repository"

module Input
  # ボタンの長押しを見つける。
  #
  # 押し続けた長さが設定に届いた時点で 1 回だけ知らせ、離すまで次は知らせない。
  # 押したまま眠ってしまっても、切り替えが繰り返されない。
  class LongPress
    Log = ::Log.for("input")

    property settings : Settings = Settings.new

    def initialize(@repository : Repository)
      @held_since = nil.as(Time::Instant?)
      @fired = false
      # 直近に見たボタンの状態。変わったときだけログへ書くために持つ。
      @seen = {nil.as(UInt64?), nil.as(UInt64?)}
    end

    # 主ループから繰り返し呼ぶ。長押しが成立した拍にだけ真を返す。
    def step(now : Time::Instant = Time.instant) : Bool
      unless @settings.enabled
        reset
        return false
      end

      left = @repository.buttons(Hand::Left)
      right = @repository.buttons(Hand::Right)
      trace(left, right)

      unless held?(left, right)
        reset
        return false
      end

      since = @held_since ||= now
      return false if @fired
      return false if now - since < @settings.hold

      @fired = true
      true
    end

    private def held?(left : UInt64?, right : UInt64?) : Bool
      mask = 1_u64 << @settings.button
      left_down = !left.nil? && left & mask != 0
      right_down = !right.nil? && right & mask != 0
      case @settings.hands
      in .left?   then left_down
      in .right?  then right_down
      in .either? then left_down || right_down
      in .both?   then left_down && right_down
      end
    end

    private def reset : Nil
      @held_since = nil
      @fired = false
    end

    # 押されているボタンを debug で残す。
    #
    # ボタンの番号はコントローラーの種類で違う。設定に書く番号を決めるときに、
    # 押したボタンがどのビットに出るかをここで確かめられる。
    private def trace(left : UInt64?, right : UInt64?) : Nil
      return if {left, right} == @seen

      @seen = {left, right}
      Log.debug { "押されているボタン: 左 #{describe(left)} 右 #{describe(right)}" }
    end

    private def describe(buttons : UInt64?) : String
      return "なし（コントローラーを読めない）" unless buttons
      pressed = (0...64).select { |bit| buttons & (1_u64 << bit) != 0 }
      pressed.empty? ? "なし" : pressed.join(",")
    end
  end

  # コントローラーの指す先で、向きを決める。
  #
  # 始めてから終えるまでの間、トリガーを引いている手のコントローラーが指す水平の向きを返す。
  # トリガーを離すと、向きはそこで止まる。手を下ろしても、決めた向きは動かない。
  # 向きを保存する操作は持たない。受け取った向きをどうするかは、呼ぶ側が決める。
  class Steer
    Log = ::Log.for("input")

    # 引いている間だけ向きを動かすボタン（EVRButtonId）。トリガーである。
    BUTTON = 33
    # 長押しのボタンがトリガーのときに、代わりに使うボタン。グリップである。
    # 同じボタンで向きを動かすと、動かしている間に長押しが成立し、合わせている途中の向きが保存される。
    FALLBACK_BUTTON = 2

    # 向きを動かすのに使うボタン。
    property button : Int32 = BUTTON

    # 長押しのボタンと重ならないボタンを選ぶ。
    def self.button_for(long_press : Settings) : Int32
      long_press.enabled && long_press.button == BUTTON ? FALLBACK_BUTTON : BUTTON
    end

    # 最後にトリガーを引いてからこの長さが過ぎたら、やめたものとして扱う。
    # 決めずに眠ってしまっても、体の上の矢印が朝まで残らない。
    TIMEOUT = 2.minutes

    # コントローラーの指す向きの水平の成分がこれより短いと、向きを決めない。
    # 真上や真下を指しているときは、わずかな手の傾きで水平の向きが大きく振れる。
    MIN_HORIZONTAL = 0.35

    def initialize(@repository : Repository)
      @deadline = nil.as(Time::Instant?)
      # 向きを動かしている手。両手で引いたときは、先に引いた手を使い続ける。
      @hand = nil.as(Hand?)
    end

    def active? : Bool
      !@deadline.nil?
    end

    # いま、トリガーを引いて向きを動かしているか。
    def steering? : Bool
      !@hand.nil?
    end

    def start(now : Time::Instant = Time.instant) : Nil
      @deadline = now + TIMEOUT
      @hand = nil
    end

    def stop : Nil
      @deadline = nil
      @hand = nil
    end

    # 始めてから、何も操作されないまま期限を過ぎたか。
    def expired?(now : Time::Instant = Time.instant) : Bool
      deadline = @deadline
      !deadline.nil? && now >= deadline
    end

    # 主ループから繰り返し呼ぶ。向きを動かしている間、その向きを返す。
    #
    # 返すのはスタンディング空間での向き（ラジアン）で、+Z を 0、+X の側を正とする。
    # ダッシュボードが開いている間は返さない。トリガーは画面のボタンを押すのに使われている。
    def step(now : Time::Instant = Time.instant) : Float64?
      return nil unless active?

      if @repository.dashboard_open?
        @hand = nil
        return nil
      end

      hand = held_hand
      @hand = hand
      return nil unless hand

      @deadline = now + TIMEOUT
      @repository.pose(hand).try { |matrix| Steer.heading(matrix) }
    end

    # コントローラーの姿勢から、指している水平の向きを求める。決められなければ nil を返す。
    #
    # OpenVR の機器は、自分の -Z の向きを前にしている。行列の 3 列目が機器の +Z の向きである。
    def self.heading(matrix : StaticArray(Float32, 12)) : Float64?
      x = -matrix[2].to_f64
      z = -matrix[10].to_f64
      return nil unless x.finite? && z.finite?
      return nil unless Math.hypot(x, z) >= MIN_HORIZONTAL
      Math.atan2(x, z)
    end

    private def held_hand : Hand?
      mask = 1_u64 << @button
      held = [Hand::Left, Hand::Right].select do |hand|
        buttons = @repository.buttons(hand)
        !buttons.nil? && buttons & mask != 0
      end
      current = @hand
      return current if current && held.includes?(current)
      # 両手で同時に引き始めたときは、右手を使う。
      held.last?
    end
  end

  # 振動のパターンを鳴らす。
  #
  # OpenVR の振動は 1 回が数ミリ秒で終わる。続けて震わせるには呼び続ける必要があるので、
  # 主ループの 1 拍ごとに、震わせる区間の中にいれば 1 回ずつ鳴らす。
  class Haptics
    property? enabled : Bool = true

    def initialize(@repository : Repository)
      @pattern = [] of Buzz
      @started = nil.as(Time::Instant?)
    end

    # パターンを最初から鳴らす。鳴っている途中なら、置き換える。
    def play(pattern : Array(Buzz), now : Time::Instant = Time.instant) : Nil
      return unless enabled?
      @pattern = pattern
      @started = now
    end

    def playing? : Bool
      !@started.nil?
    end

    # 主ループから繰り返し呼ぶ。
    def step(now : Time::Instant = Time.instant) : Nil
      started = @started
      return unless started

      elapsed = now - started
      @pattern.each do |buzz|
        if elapsed < buzz.on
          @repository.pulse(Hand::Left)
          @repository.pulse(Hand::Right)
          return
        end
        elapsed -= buzz.on
        return if elapsed < buzz.off
        elapsed -= buzz.off
      end
      @started = nil
    end
  end
end
