require "log"
require "./models"
require "./repository"

module Height
  # ロストの検知、復帰後の高さの判定、基準位置の書き直し。
  #
  # 流れは次のとおりである。
  #
  # 1. トラッキングできている間、HMD の位置を短い窓に溜める。
  # 2. トラッキングを失ったら、窓から「ロスト前の位置」を決めて固定する。
  # 3. 復帰したら、設定の時間だけ待ってから「復帰後の位置」を測る。
  # 4. 高さの差が下限と上限の間にあれば、差の分だけ基準位置を動かす。
  # 5. 動かした後にもう一度測り、戻っていなければ回数の上限まで繰り返す。
  #
  # 判断に使う時間と回数のうち、設定に出していないものは定数として持つ。
  # どれも実機の記録で確かめた値ではない。
  class Usecase
    Log = ::Log.for("height")

    # SteamVR へつないでから、高さを測り始めるまでに待つ長さ。
    #
    # 起動の直後は、基準位置と HMD の位置が初期化で何度か飛ぶ。
    # その間の値を「ロスト前の位置」に使うと、初期化の動きを高さのずれとして直してしまう。
    STARTUP_GRACE = 30.seconds

    # 位置を溜める窓の長さ。
    WINDOW = 3.seconds

    # ロストの直前のうち、ロスト前の位置に使わない長さ。
    #
    # トラッキングを失う直前の位置は、既に崩れ始めていることがある。
    # 窓のうち、ここより古い部分だけを使う。復帰後の位置を測るときの長さにも使う。
    MARGIN = 1.second

    # 位置を決めるのに要る最小の標本数。
    MIN_SAMPLES = 5

    # 1 回のロストについて書き直す回数の上限。
    #
    # 書き直した後で、高さを変えているほかのアプリが自分の値を書き戻すことがある。
    # 何度でも書き直すと、そのアプリと交互に書き続けることになる。
    MAX_ATTEMPTS = 3

    # 手動で戻すときに、変わっていないと見なす差。
    MANUAL_EPSILON = 0.005

    # 持っておく履歴の件数。
    HISTORY_LIMIT = 50

    # いまどの段階にいるか。
    enum Phase
      # 測っていない。動かさない設定か、SteamVR につながっていないか、起動の直後である。
      Idle
      # トラッキングできていて、位置を溜めている。
      Tracking
      # トラッキングを失っている。
      Lost
      # 復帰して、位置が落ち着くのを待っている。
      Settling
    end

    getter phase : Phase = Phase::Idle
    getter settings : Settings
    # 新しいものを末尾に置く。
    getter history : Array(Record) = [] of Record
    # 手動で覚えた高さ。
    getter remembered_height : Float64?
    # 測り始めてからトラッキングを失った回数。落ち着く前に失い直したぶんは数えない。
    getter lost_count : Int32 = 0

    private record Sample, at : Time::Instant, position : Position

    # 自動で書き直してよいかを問うフック。composition root が睡眠モードの状態を差し込む。
    #
    # 判定のたびに問う。ロストの間に起きて睡眠モードを切った場合、
    # 復帰後に見える高さの差は頭が動いたぶんであり、直すわけにはいかない。
    # 手動の操作はこれを問わない。利用者がその場で選んだ操作である。
    property sleeping : Proc(Bool) = -> { true }

    # 記録を 1 件足すたびに呼ぶフック。composition root が通知を差し込む。
    property on_record : Proc(Record, Nil) = ->(_record : Record) { }

    def initialize(@repository : Repository, @settings : Settings = Settings.new, @clock : Proc(Time) = -> { Time.local })
      @window = [] of Sample
      @session = 0_i64
      @connected_at = nil.as(Time::Instant?)
      # ロスト前の位置。復帰後の判定が済むまで固定する。
      @baseline = nil.as(Position?)
      @lost_at = nil.as(Time::Instant?)
      @lost_for = Time::Span.zero
      @recovered_at = nil.as(Time::Instant?)
      # このロストについて書き直した回数。
      @attempts = 0
      # 直近のロストの前にあった高さ。手動で戻すときの戻し先に使う。
      @last_baseline_height = nil.as(Float64?)
    end

    # 設定を差し替える。
    #
    # 測りかけの状態は捨てる。待つ長さや上限が途中で変わると、
    # 古い設定で始めた判定を新しい設定で終えることになる。
    def settings=(settings : Settings) : Settings
      reset unless settings == @settings
      @settings = settings
    end

    # 主ループから決まった間隔で呼ぶ 1 拍。
    def step(now : Time::Instant = Time.instant) : Nil
      if @settings.mode.off? || !@repository.available?
        reset
        return
      end

      # つなぎ直した後の位置は、前の起動のものと比べられない。
      if @session != @repository.session
        reset
        @session = @repository.session
        @connected_at = now
      end
      connected_at = @connected_at ||= now
      return if now - connected_at < STARTUP_GRACE

      sample = @repository.hmd_sample
      return unless sample

      case @phase
      in .idle?
        start_tracking(now, sample) if sample.tracked?
      in .tracking?
        sample.tracked? ? push(now, sample) : lose(now, sample)
      in .lost?
        recover(now, sample) if sample.tracked?
      in .settling?
        sample.tracked? ? settle(now, sample) : lose_again(now)
      end
    end

    # 今の HMD の高さを覚える。
    def remember : ManualResult
      sample = current_sample
      return ManualResult.new(ManualOutcome::NotTracked) unless sample

      height = sample.position.y
      @remembered_height = height
      Log.info { "今の高さを覚えた: #{signed(height)} m" }
      ManualResult.new(ManualOutcome::Remembered, height)
    end

    # 覚えた高さへ戻す。覚えていなければ、直近のロストの前にあった高さへ戻す。
    #
    # 動かし方の設定に依らず書き込む。利用者がその場で選んだ操作である。
    # 下限は見ない。小さなずれでも、押した人は直したいはずである。
    # 上限は見る。頭が大きく動いた後に押すと、その移動まで打ち消してしまう。
    def restore : ManualResult
      target = @remembered_height || @last_baseline_height
      return ManualResult.new(ManualOutcome::NothingRemembered) unless target

      sample = current_sample
      return ManualResult.new(ManualOutcome::NotTracked) unless sample

      delta = sample.position.y - target
      if delta.abs < MANUAL_EPSILON
        settle_manually
        return ManualResult.new(ManualOutcome::AlreadyThere)
      end
      return ManualResult.new(ManualOutcome::OutOfRange, delta) if delta.abs > @settings.max_correction
      return ManualResult.new(ManualOutcome::WriteFailed, delta) unless shift(delta)

      # 書き直す前の位置は窓に残さない。残すと、次のロスト前の位置に古い高さが混ざる。
      @window.clear
      settle_manually
      ManualResult.new(ManualOutcome::Restored, delta)
    end

    # 手動で高さを決めたら、復帰後の自動の判定を打ち切る。
    #
    # 落ち着くのを待っている間に手動で戻した場合、判定を残すと、
    # ロスト前の高さとの差を見つけて、利用者が選んだ高さを書き直してしまう。
    private def settle_manually : Nil
      return unless @phase.settling?

      @phase = Phase::Tracking
      @baseline = nil
      @recovered_at = nil
      @attempts = 0
      Log.info { "手動で高さを決めたため、復帰後の自動の判定を打ち切る" }
    end

    private def reset : Nil
      @phase = Phase::Idle
      @window.clear
      @connected_at = nil
      @session = 0_i64
      @baseline = nil
      @lost_at = nil
      @recovered_at = nil
      @attempts = 0
      @lost_count = 0
    end

    private def current_sample : HmdSample?
      return nil unless @repository.available?

      sample = @repository.hmd_sample
      sample if sample && sample.tracked?
    end

    private def start_tracking(now : Time::Instant, sample : HmdSample) : Nil
      @phase = Phase::Tracking
      @window.clear
      push(now, sample)
    end

    private def push(now : Time::Instant, sample : HmdSample) : Nil
      @window << Sample.new(now, sample.position)
      oldest = now - WINDOW
      @window.reject! { |entry| entry.at < oldest }
    end

    private def lose(now : Time::Instant, sample : HmdSample) : Nil
      @baseline = position_between(now - WINDOW, now - MARGIN)
      @last_baseline_height = @baseline.try(&.y) || @last_baseline_height
      @lost_at = now
      @attempts = 0
      @window.clear
      @phase = Phase::Lost
      @lost_count += 1
      Log.info { "HMD がトラッキングを失った (tracking result #{sample.tracking_result})" }
    end

    private def recover(now : Time::Instant, sample : HmdSample) : Nil
      @lost_for = @lost_at.try { |lost_at| now - lost_at } || Time::Span.zero
      wait_for_settle(now)
      push(now, sample)
    end

    # 落ち着くのを待っている間にまた失った。
    #
    # ロスト前の位置は固定したままにする。待っている間の位置で置き換えると、
    # ずれた後の高さを「元の高さ」として覚えることになる。
    private def lose_again(now : Time::Instant) : Nil
      @window.clear
      @phase = Phase::Lost
      Log.debug { "落ち着く前にまたトラッキングを失った" }
    end

    private def wait_for_settle(now : Time::Instant) : Nil
      @recovered_at = now
      @window.clear
      @phase = Phase::Settling
    end

    private def settle(now : Time::Instant, sample : HmdSample) : Nil
      push(now, sample)
      recovered_at = @recovered_at
      return if recovered_at && now - recovered_at < @settings.settle

      current = position_between(now - MARGIN, now)
      # 待つ長さが短い設定では、標本が足りないことがある。足りるまで待つ。
      return unless current

      judge(now, current)
    end

    private def judge(now : Time::Instant, current : Position) : Nil
      baseline = @baseline
      unless baseline
        finish(Outcome::NoBaseline)
        return
      end

      delta = current.y - baseline.y
      horizontal = current.horizontal_distance(baseline)

      if delta.abs < @settings.min_correction
        # 書き直した後の確認で戻っていた場合は、書き直したときに記録してある。
        finish(Outcome::Unchanged, delta, horizontal) if @attempts == 0
        @phase = Phase::Tracking
        return
      end

      if delta.abs > @settings.max_correction
        finish(Outcome::OutOfRange, delta, horizontal)
        return
      end

      if @settings.mode.observe?
        finish(Outcome::Observed, delta, horizontal)
        return
      end

      unless @sleeping.call
        finish(Outcome::NotSleeping, delta, horizontal)
        return
      end

      if @attempts >= MAX_ATTEMPTS
        finish(Outcome::GaveUp, delta, horizontal)
        return
      end

      unless shift(delta)
        finish(Outcome::WriteFailed, delta, horizontal)
        return
      end

      @attempts += 1
      add_record(Outcome::Corrected, delta, horizontal)
      # 書き直した結果を確かめるため、もう一度落ち着くのを待つ。
      wait_for_settle(now)
    end

    # このロストについての判定を終え、位置を溜める段階へ戻る。
    #
    # 窓は残す。復帰後に溜めた位置は、次のロスト前の位置にそのまま使える。
    private def finish(outcome : Outcome, delta : Float64 = 0.0, horizontal : Float64 = 0.0) : Nil
      add_record(outcome, delta, horizontal)
      @phase = Phase::Tracking
    end

    private def add_record(outcome : Outcome, delta : Float64, horizontal : Float64) : Nil
      record = Record.new(@clock.call, outcome, @lost_for, delta, horizontal)
      @history << record
      @history.shift if @history.size > HISTORY_LIMIT

      detail = "ロスト #{@lost_for.total_seconds.round(1)} 秒、高さの差 #{signed(delta)} m、水平の差 #{signed(horizontal)} m"
      case outcome
      in .unchanged?
        Log.info { "復帰した。高さは変わっていない: #{detail}" }
      in .observed?
        Log.info { "復帰した。高さがずれているが、観察だけの設定のため書き込まない: #{detail}" }
      in .corrected?
        Log.info { "復帰した。高さを戻した（#{@attempts} 回目）: #{detail}" }
      in .not_sleeping?
        Log.info { "復帰した。高さがずれているが、睡眠モードではないため書き込まない: #{detail}" }
      in .out_of_range?
        Log.warn { "復帰した。ずれが上限 #{@settings.max_correction} m を超えているため書き込まない: #{detail}" }
      in .no_baseline?
        Log.info { "復帰した。ロストの前に高さを測れていなかったため比べられない: #{detail}" }
      in .write_failed?
        Log.error { "復帰した。高さがずれているが、基準位置を書き直せなかった: #{detail}" }
      in .gave_up?
        Log.warn { "復帰した。#{MAX_ATTEMPTS} 回書き直しても高さが戻らないため打ち切る: #{detail}" }
      end
      @on_record.call(record)
    end

    # 基準位置を動かして、HMD の高さを delta だけ下げる。
    private def shift(delta : Float64) : Bool
      pose = @repository.zero_pose
      return false unless pose

      unless pose.plausible?
        Log.error { "読んだ基準位置が異常な値のため書き直さない: #{pose}" }
        return false
      end

      updated = pose.raised(delta)
      # 元の値をログへ残す。書き直しは SteamVR の設定として確定するため、
      # 誤って動かしたときに手で戻す材料が要る。
      Log.info { "基準位置を書き直す: #{pose} -> #{updated}" }
      @repository.write_zero_pose(updated)
    end

    # 窓のうち、指定した範囲にある位置の中央値。標本が足りなければ nil を返す。
    #
    # 平均ではなく中央値を使う。トラッキングが崩れかけた 1 点が大きく外れることがあり、
    # 平均はそれに引かれる。
    private def position_between(from : Time::Instant, to : Time::Instant) : Position?
      positions = @window.select { |sample| sample.at >= from && sample.at <= to }.map(&.position)
      return nil if positions.size < MIN_SAMPLES

      Position.new(median(positions.map(&.x)), median(positions.map(&.y)), median(positions.map(&.z)))
    end

    private def median(values : Array(Float64)) : Float64
      sorted = values.sort
      middle = sorted.size // 2
      sorted.size.odd? ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    end

    private def signed(value : Float64) : String
      "%+.3f" % value
    end
  end
end
