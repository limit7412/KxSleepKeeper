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
