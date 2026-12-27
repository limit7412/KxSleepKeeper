require "log"
require "./models"
require "./protocol"
require "./repository"

module Anchor
  # 固定と解除の判断を持ち、ドライバへ指示を出す。
  #
  # 固定しているかどうかの正は、ドライバの側にある。
  # ドライバは SteamVR と一緒に立ち上がり直し、常駐アプリからの知らせが途絶えれば自分で固定を解く。
  # ここは 1 秒ごとにドライバの状態を読み、自分の認識をそれへ合わせる。
  class Usecase
    Log = ::Log.for("anchor")

    # ドライバの状態を読む間隔。この問い合わせが、常駐アプリが動いている知らせを兼ねる。
    # ドライバは知らせが 10 秒途絶えると固定を解く。
    POLL_INTERVAL = 1.second

    # 睡眠モードに入ったのに固定できなかったとき、試し直す間隔。
    # 睡眠モードへ入った時点では、トラッカーがまだ出ていないことがある。
    SLEEP_RETRY_INTERVAL = 5.seconds

    # HMD の番号。OpenVR では常に 0 である。
    HEAD_INDEX = 0

    # 姿勢がこのミリ秒より長くドライバを通っていない機器は、通っていないものとして記録する。
    STALE_MS = 2000_u32

    property settings : Settings = Settings.new
    # 睡眠中かを返す。睡眠モードを読めていない間は偽を返すものを渡す。
    property sleeping : Proc(Bool) = -> { false }
    # 固定の状態が変わったときと、操作が失敗したときに呼ばれる。
    property on_event : Proc(Event, Nil) = ->(_event : Event) { }

    getter link : Link = Link::Unknown
    # 直近に読んだドライバの状態。
    getter status : DriverStatus? = nil
    # 直近の固定で対象にした機器。
    getter targets : Array(Target) = [] of Target

    def initialize(@driver : DriverLink, @directory : DeviceDirectory)
      @anchored = false
      @next_poll = nil.as(Time::Instant?)
      # 直近に見た睡眠の状態。切り替わりを捉えるために持つ。
      @was_sleeping = nil.as(Bool?)
      # 睡眠モードによる固定を、まだ果たせていないか。
      @sleep_pending = false
      @next_sleep_retry = nil.as(Time::Instant?)
      # 睡眠モードを抜けたことによる解除を、まだ果たせていないか。
      @wake_pending = false
      @next_wake_retry = nil.as(Time::Instant?)
      # 睡眠モードによる固定の失敗を知らせ済みか。試し直すたびに知らせないために持つ。
      @sleep_failure_reported = false
      # 直近に記録した、姿勢がドライバを通っていない機器。変わったときだけ書くために持つ。
      @reported_stale = [] of Int32
    end

    def anchored? : Bool
      @anchored
    end

    # 固定していれば解除し、していなければ固定する。
    def toggle : Outcome
      @anchored ? release(Reason::Manual) : anchor(Reason::Manual)
    end

    # 今の向きを基準にして固定する。固定している間に呼ぶと、基準を取り直す。
    def anchor(reason : Reason = Reason::Manual) : Outcome
      # 利用者が自分で操作したら、睡眠モードによる固定の試し直しはやめる。
      if reason.manual?
        @sleep_pending = false
        @wake_pending = false
      end
      outcome, targets = try_anchor
      @targets = targets if outcome.anchored?
      report(outcome, reason, targets)
      outcome
    end

    def release(reason : Reason = Reason::Manual) : Outcome
      if reason.manual?
        @sleep_pending = false
        @wake_pending = false
      end
      outcome = try_release
      report(outcome, reason, @targets)
      outcome
    end

    # 主ループから繰り返し呼ぶ。
    def step(now : Time::Instant = Time.instant) : Nil
      follow_sleep(now)

      next_poll = @next_poll
      return if next_poll && now < next_poll
      @next_poll = now + POLL_INTERVAL
      poll
    end

    # 常駐アプリの終了のときに呼ぶ。固定していれば解く。
    #
    # 解かずに終えても、ドライバは知らせが途絶えた 10 秒後に自分で解く。
    # その 10 秒のあいだ、利用者には外す手段が無いので、ここで解いておく。
    def shutdown : Nil
      return unless @anchored
      release(Reason::Shutdown)
    end

    # 機器の一覧から、固定の対象と役割を選ぶ。
    #
    # トラッキングシステムの名前が一致する機器を、シリアル番号に含まれる部位の名前で振り分ける。
    # Standable のトラッカーは、シリアル番号が "Hips" や "Foot Left" のような部位の名前になっている。
    def self.select_targets(devices : Array(Device), tracking_system : String) : Array(Target)
      targets = [] of Target
      devices.each do |device|
        next unless device.connected
        next unless device.tracking_system.compare(tracking_system, case_insensitive: true) == 0
        next if device.index == HEAD_INDEX
        role = role_for(device.serial)
        targets << Target.new(device.index, role) if role
      end
      targets.first(Protocol::MAX_TARGETS)
    end

    def self.role_for(serial : String) : Role?
      name = serial.downcase
      case name
      when .includes?("hip"), .includes?("waist"), .includes?("pelvis") then Role::Hips
      when .includes?("chest")                                          then Role::Torso
      when .includes?("knee")                                           then Role::Leg
      when .includes?("foot"), .includes?("feet"), .includes?("ankle")  then Role::Foot
      end
    end

    private def try_anchor : {Outcome, Array(Target)}
      none = [] of Target
      return {Outcome::Disabled, none} unless @settings.enabled
      return {Outcome::NotConnected, none} unless @directory.available?

      devices = @directory.devices
      targets = Usecase.select_targets(devices, @settings.tracking_system)
      unless targets.any?(&.role.hips?)
        Log.info { "固定の対象が見つからない。機器: #{describe(devices)}" }
        return {Outcome::NoTrackers, none}
      end

      status = call(Protocol.anchor_request(@settings.mode, HEAD_INDEX, targets))
      return {link_failure, none} unless status

      outcome =
        case status.result
        when Protocol::RESULT_OK      then status.state.anchored? ? Outcome::Anchored : Outcome::Rejected
        when Protocol::RESULT_NO_HEAD then Outcome::NoHead
        when Protocol::RESULT_NO_HIPS then Outcome::NoHips
        else                               Outcome::Rejected
        end
      # 姿勢が通っていない理由が、関数を掴めていないことにある場合は、そちらを伝える。
      outcome = Outcome::HookMissing if !outcome.anchored? && status.hooks == 0
      {outcome, targets}
    end

    private def try_release : Outcome
      return Outcome::NotAnchored unless @anchored

      status = call(Protocol.release_request)
      return link_failure unless status
      status.result == Protocol::RESULT_OK ? Outcome::Released : Outcome::Rejected
    end

    # 要求を送り、応答からつながりと固定の状態を写す。使える応答が無ければ nil を返す。
    private def call(request : Bytes) : DriverStatus?
      bytes = @driver.call(request)
      status = bytes.try { |response| Protocol.parse(response) }

      link =
        if status.nil?
          Link::Missing
        elsif status.result == Protocol::RESULT_UNSUPPORTED_VERSION
          Link::Incompatible
        else
          Link::Ready
        end
      update_link(link)

      unless link.ready?
        @status = nil
        @anchored = false
        return nil
      end

      @status = status
      # 解除の途中は、固定していないものとして扱う。もう一度押せば固定し直せる。
      @anchored = status.try(&.state.anchored?) || false
      status
    end

    private def link_failure : Outcome
      @link.incompatible? ? Outcome::DriverIncompatible : Outcome::DriverMissing
    end

    private def update_link(link : Link) : Nil
      return if link == @link

      @link = link
      case link
      in .unknown?      then nil
      in .missing?      then Log.info { "ドライバが応答しない" }
      in .incompatible? then Log.warn { "ドライバの通信の形式の版が合わない。ドライバと本体を同じ版に揃える必要がある" }
      in .ready?        then Log.info { "ドライバとつながった" }
      end
    end

    # ドライバの状態を読み、自分の認識を合わせる。
    private def poll : Nil
      return unless @settings.enabled
      # SteamVR が動いていなければ、ドライバも動いていない。
      unless @directory.available?
        update_link(Link::Unknown)
        @status = nil
        @anchored = false
        return
      end

      was_anchored = @anchored
      status = call(Protocol.status_request)
      if was_anchored && !@anchored
        # こちらが解いていないのに外れている。ドライバが自分で解いたか、SteamVR が立ち上がり直した。
        Log.warn { "ドライバの側で固定が外れていた" }
        @on_event.call(Event.new(Outcome::Released, Reason::Driver, @settings.mode, @targets))
      elsif !was_anchored && @anchored
        # 常駐アプリが立ち上がり直した後に、ドライバが固定を保っていた場合がこれにあたる。
        Log.info { "ドライバが固定を保っていたので、その状態を引き継ぐ" }
      end
      report_stale(status) if status
    end

    # 固定しているのに姿勢がドライバを通っていない機器を記録する。
    #
    # 対象のトラッカーを出しているドライバの呼び出しが、差し替えた関数を通っていないと、
    # 固定は入ったことになっているのに何も変わらない。その状態をログで見分けられるようにする。
    private def report_stale(status : DriverStatus) : Nil
      stale = [] of Int32
      if status.state.anchored?
        stale << status.head if stale?(status.head_age_ms)
        status.devices.each { |device| stale << device.index if stale?(device.age_ms) }
      end
      return if stale == @reported_stale

      @reported_stale = stale
      if stale.empty?
        Log.info { "対象の機器の姿勢が、すべてドライバを通っている" }
      else
        Log.warn { "姿勢がドライバを通っていない機器がある（番号 #{stale.join(", ")}）。この機器は補正されない" }
      end
    end

    private def stale?(age_ms : UInt32?) : Bool
      age_ms.nil? || age_ms > STALE_MS
    end

    # 睡眠モードの切り替わりに合わせて固定と解除を行う。
    private def follow_sleep(now : Time::Instant) : Nil
      unless @settings.enabled && @settings.follow_sleep
        @was_sleeping = nil
        @sleep_pending = false
        @wake_pending = false
        return
      end

      asleep = @sleeping.call
      unless asleep == @was_sleeping
        was = @was_sleeping
        @was_sleeping = asleep
        if asleep
          # 起動した時点で既に睡眠モードだった場合も、入ったものとして扱う。
          @sleep_pending = true
          @wake_pending = false
          @sleep_failure_reported = false
          @next_sleep_retry = nil
        else
          @sleep_pending = false
          # 起動した時点で睡眠モードでなかっただけなら、解くものは無い。
          # 固定しているかは、ここでは見ない。直前の通信が失敗していると、
          # ドライバは固定したままなのに、こちらは固定していないと思っている。
          @wake_pending = !was.nil? && was
          @next_wake_retry = nil
        end
      end

      finish_wake(now)

      return unless @sleep_pending
      next_retry = @next_sleep_retry
      return if next_retry && now < next_retry

      if @anchored
        # 利用者が先に手で固定していた。その基準を尊重して、取り直さない。
        @sleep_pending = false
        return
      end

      outcome, targets = try_anchor
      if outcome.anchored?
        @sleep_pending = false
        @targets = targets
        report(outcome, Reason::Sleep, targets)
      else
        @next_sleep_retry = now + SLEEP_RETRY_INTERVAL
        # 失敗は最初の 1 回だけ知らせる。試し直すたびに振動やバルーンを出すと、眠りを妨げる。
        report(outcome, Reason::Sleep, targets) unless @sleep_failure_reported
        @sleep_failure_reported = true
      end
    end

    # 睡眠モードを抜けたことによる解除を果たす。
    #
    # 解除の要求が通信の失敗で届かなかった場合に、1 回で諦めると固定が残る。
    # こちらは状態を尋ね続けるので、ドライバは指示が途絶えたとも見なさず、自分からは外さない。
    # このため、ドライバの状態を確かめられるまで試し直す。
    private def finish_wake(now : Time::Instant) : Nil
      return unless @wake_pending
      next_retry = @next_wake_retry
      return if next_retry && now < next_retry

      # SteamVR が動いていなければ、ドライバも固定も無い。
      unless @directory.available?
        @wake_pending = false
        return
      end

      # 固定しているかを、ドライバに尋ねて確かめる。
      unless call(Protocol.status_request)
        @next_wake_retry = now + SLEEP_RETRY_INTERVAL
        return
      end
      unless @anchored
        @wake_pending = false
        return
      end

      outcome = try_release
      if outcome.released?
        @wake_pending = false
        report(outcome, Reason::Sleep, @targets)
      else
        @next_wake_retry = now + SLEEP_RETRY_INTERVAL
      end
    end

    private def report(outcome : Outcome, reason : Reason, targets : Array(Target)) : Nil
      Log.info { "#{reason.to_s.downcase}: #{outcome.to_s.underscore}（方式 #{@settings.mode.to_s.downcase}、対象 #{describe(targets)}）" }
      @on_event.call(Event.new(outcome, reason, @settings.mode, targets))
    end

    private def describe(targets : Array(Target)) : String
      return "なし" if targets.empty?
      targets.map { |target| "#{target.index}:#{target.role.to_s.downcase}" }.join(" ")
    end

    private def describe(devices : Array(Device)) : String
      return "なし" if devices.empty?
      devices.map { |device| "#{device.index}:#{device.tracking_system}/#{device.serial}" }.join(" ")
    end
  end
end
