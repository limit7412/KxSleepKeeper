require "log"
require "./models"
require "./repository"

module Height
  # ロストの検知、復帰後の基準位置の判定、基準位置の書き直し。
  #
  # 流れは次のとおりである。
  #
  # 1. トラッキングできている間、基準位置を短い窓に溜める。
  # 2. トラッキングを失ったら、窓から「ロスト前の基準位置」を決めて固定する。
  # 3. 復帰したら、設定の時間だけ待ってから基準位置を読む。ロストが MIN_LOST に満たなければ、判定せずに 1 へ戻る。
  # 4. 高さか水平の距離の差が下限以上で、どちらも上限以下なら、ロスト前の基準位置を書き戻す。
  #    ただし、ロストの前後で基準位置が滑らかに動いていたら、利用者の操作と見て戻さない。
  #    高さを記憶してあれば、高さだけはロスト前の値ではなく、記憶したときの基準位置の値にする。
  # 5. 書いた後にもう一度読み、戻っていれば記録する。戻っていなければ回数の上限まで書き直す。
  #
  # 戻すのは高さ、水平の位置、向きの 3 つである。
  # SteamVR が部屋の設定を読み直すと、基準位置は保存してあった値へ丸ごと替わる。
  # 高さだけを戻すと、寝ている場所が横へずれたまま残る。
  #
  # 書き直すかどうかは基準位置の変化だけで決め、HMD の位置では決めない。
  # ロストして復帰しただけで基準位置が変わっていなければ、HMD がどこに見えていても書かない。
  # トラッキングが乱れると、基準位置は動かないまま HMD の位置だけが飛ぶことがある。
  # それを基準位置で打ち消すと、乱れが収まった後にずれが残る。
  #
  # トラッキングできている間の基準位置の変化は、利用者の操作として受け入れる。
  # ほかのアプリでプレイスペースを動かす操作と、意図しない変化とを区別できないためである。
  #
  # 復帰してから判定するまでの待ちの間は、この 2 つを動き方で区別する。
  # 手でプレイスペースを動かすと、基準位置は何拍もかけて少しずつ動く。
  # SteamVR が基準位置を読み直したときは、1 拍で別の値へ替わる。
  # 読み直しの実例は純正の Lighthouse ドライバでの 1 回だけで、そのときはロストの間に替わり、復帰した時点で別の値になっていた。
  #
  # HMD の位置も溜めるが、使うのは手動で戻すときの戻し先とログだけである。
  #
  # 記憶は 2 つの値を持つ。HMD の高さと、そのときの基準位置である。
  # 手動で戻すときは HMD の高さを合わせ、自動で戻すときは基準位置の高さを合わせる。
  # 自動の判定は寝ている間に走り、そのときの頭の高さは記憶したときと同じとは限らない。
  # HMD の高さを合わせると、姿勢の違いまで床の高さへ持ち込むことになる。
  #
  # 判断に使う時間と回数のうち、設定に出していないものは定数として持つ。
  class Usecase
    Log = ::Log.for("height")

    # SteamVR へつないでから、高さを測り始めるまでに待つ長さ。
    #
    # 起動の直後は、基準位置と HMD の位置が初期化で何度か飛ぶ。
    # その間の値を「ロスト前の基準位置」に使うと、初期化の動きを高さのずれとして直してしまう。
    STARTUP_GRACE = 30.seconds

    # 基準位置と HMD の位置を溜める窓の長さ。
    WINDOW = 3.seconds

    # ロストの直前のうち、ロスト前の値に使わない長さ。
    #
    # 基準位置の読み直しが、ロストを検知する少し前に起きることがある。
    # その値をロスト前の基準位置にすると、変わった後の高さを元の高さとして覚える。
    # HMD の位置も、トラッキングを失う直前には既に崩れ始めていることがある。
    # 窓のうち、ここより古い部分だけを使う。復帰後の値を見るときの長さにも使う。
    MARGIN = 1.second

    # HMD の位置を決めるのに要る最小の標本数。
    MIN_SAMPLES = 5

    # 基準位置が動いている最中と見なす差。
    #
    # 判定の直前の MARGIN の間にこれ以上動いていたら、止まるまで判定を待つ。
    # 動いている途中の値と比べると、戻す量を誤る。
    STABLE_EPSILON = 0.005

    # 1 回のロストについて書き直す回数の上限。
    #
    # 書き直した後で、高さを変えているほかのアプリが自分の値を書き戻すことがある。
    # 何度でも書き直すと、そのアプリと交互に書き続けることになる。
    MAX_ATTEMPTS = 3

    # 最初に書いてから、戻ったかを確かめるまでに待つ長さ。
    #
    # SteamVR が確定を受け付けたと返しても、基準位置が変わらないことがある。
    # 記録にある 1 例では、部屋の設定の読み直しから 5.1 秒後の確定で基準位置が変わらず、同じ値の 2 回目で変わった。
    # 2 回目の確定は 0.1 秒以内に読み取りへ現れていたので、設定の待ち時間ぶんは待たずに確かめる。
    # MARGIN より短くはしない。判定は、直前の MARGIN の間の値が揃っていることを見る。
    #
    # 2 回目から後は設定の待ち時間だけ空ける。1 回目で変わらなかった理由が分かっておらず、
    # 読み直しからの時間が関わっているなら、続けて書いても同じ結果になる。
    VERIFY_AFTER = 1.second

    # これより短いロストは判定しない。
    #
    # 睡眠中の記録では、一晩のロスト 275 回のうち 263 回が 1 秒に満たず、そのどれでも基準位置は変わっていなかった。
    # 短いロストのたびに判定を始めると、復帰後の待ちの間に利用者がプレイスペースを動かす機会が増え、
    # 操作を意図しない変化と取り違えやすくなる。
    MIN_LOST = 1.second

    # 基準位置が動いたと見なす 1 拍あたりの差。
    #
    # 基準位置は SteamVR が持つ設定値で、読むたびに揺れることは無い。
    # ゆっくり動かす操作も拾えるよう、STABLE_EPSILON より小さくしてある。
    MOTION_EPSILON = 0.001

    # 基準位置が続けてこの拍数だけ動いたら、滑らかな動きと見なす。
    #
    # 記録にある手での移動は、短いものでも 0.3 秒かかっていた。読む間隔が 100 ms なら 2 拍以上にまたがる。
    GRADUAL_STEPS = 2

    # 基準位置を続けて読めたと見なす間隔の上限。
    #
    # 読めなかった拍や短いロストを挟むと、その間に何拍かけて動いたのかが分からない。
    # これより間が空いた 2 点の差は、続けて動いた拍に数えない。読む間隔の 100 ms より長くしてある。
    MOTION_MAX_INTERVAL = 250.milliseconds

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
    # 手動で覚えた HMD の高さ。手動で戻すときの戻し先に使う。
    getter remembered_height : Float64?
    # 高さを覚えたときの基準位置。自動で戻すときの戻し先に使う。
    # 覚えたときに基準位置を読めなかったら nil のままで、自動の判定はロスト前の高さへ戻す。
    getter remembered_zero : ZeroPose?
    # 測り始めてからトラッキングを失った回数。
    # MIN_LOST に満たないものと、落ち着く前に失い直したぶんは数えない。
    getter lost_count : Int32 = 0

    private record Sample, at : Time::Instant, position : Position
    private record ZeroSample, at : Time::Instant, pose : ZeroPose

    # 基準位置が続けて動いた拍を数え、滑らかな動きがあったかを覚える。
    private class Motion
      getter? gradual : Bool = false

      def initialize
        @previous = nil.as(ZeroSample?)
        @run = 0
      end

      def feed(sample : ZeroSample) : Nil
        previous = @previous
        @previous = sample
        # 間が空いた 2 点は比べない。その間は読めておらず、何拍で動いたのかが分からない。
        unless previous && sample.at - previous.at <= MOTION_MAX_INTERVAL
          @run = 0
          return
        end

        if Motion.moved?(sample.pose, previous.pose)
          @run += 1
          @gradual = true if @run >= GRADUAL_STEPS
        else
          @run = 0
        end
      end

      # 読めない間を挟む。その前後の差は、何拍で動いたのかが分からないので数えない。
      def gap : Nil
        @previous = nil
        @run = 0
      end

      def clear : Nil
        gap
        @gradual = false
      end

      def self.moved?(pose : ZeroPose, previous : ZeroPose) : Bool
        Math.hypot(pose.lift_from(previous), pose.horizontal_distance_from(previous)) >= MOTION_EPSILON
      end

      # 並べた基準位置の中に、滑らかな動きがあるか。
      def self.gradual?(samples : Array(ZeroSample)) : Bool
        motion = new
        samples.each { |sample| motion.feed(sample) }
        motion.gradual?
      end
    end

    # 自動で書き直してよいかを問うフック。composition root が睡眠モードの状態を差し込む。
    #
    # 判定のたびに問う。ロストの間に起きて睡眠モードを切った場合、
    # その後の基準位置の変化は利用者の操作でありうるので、直すわけにはいかない。
    # 手動の操作はこれを問わない。利用者がその場で選んだ操作である。
    property sleeping : Proc(Bool) = -> { true }

    # 記録を 1 件足すたびに呼ぶフック。composition root が通知を差し込む。
    property on_record : Proc(Record, Nil) = ->(_record : Record) { }

    def initialize(@repository : Repository, @settings : Settings = Settings.new, @clock : Proc(Time) = -> { Time.local })
      @window = [] of Sample
      @zero_window = [] of ZeroSample
      @session = 0_i64
      @connected_at = nil.as(Time::Instant?)
      # ロスト前の基準位置。復帰後の判定が済むまで固定する。
      @zero_baseline = nil.as(ZeroPose?)
      # ロスト前の HMD の位置。ログへ出すために持つ。
      @baseline = nil.as(Position?)
      # 直近の判定で見た HMD の高さの差。測れなかったら nil にする。
      @hmd_delta = nil.as(Float64?)
      @lost_at = nil.as(Time::Instant?)
      @lost_for = Time::Span.zero
      @recovered_at = nil.as(Time::Instant?)
      # このロストについて書き直した回数。
      @attempts = 0
      # 復帰か書き直しから、判定までに待つ長さ。
      @wait = Time::Span.zero
      # 最初に書き直す前に見た、戻す先との高さの差と水平の距離。戻ったことを確かめた後で記録に使う。
      @corrected = {0.0, 0.0}
      # このロストを回数とログに数えたか。MIN_LOST を過ぎたときに数える。
      @counted = false
      # 落ち着くのを待っている間に失い直したロストか。
      @relost = false
      # ロストの直前に、基準位置が滑らかに動いていたか。
      @moved_before = false
      # 復帰してからの基準位置の動き。
      @motion = Motion.new
      # 高さを覚えたときの、SteamVR への接続の番号。
      @remembered_session = 0_i64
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
        sample.tracked? ? recover(now, sample) : count_loss(now, sample)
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
      # 使えない値は覚えない。覚えると、自動の判定がその値へ向けて書き直す。
      zero = @repository.zero_pose
      @remembered_zero = zero && zero.plausible? ? zero : nil
      @remembered_session = @repository.session
      Log.info { "今の高さを覚えた: #{signed(height)} m、基準位置 #{@remembered_zero || "読めなかった"}" }
      ManualResult.new(ManualOutcome::Remembered, height)
    end

    # 覚えた高さを忘れる。
    #
    # 以後、自動の判定はロスト前の高さへ戻し、手動の操作は直近のロストの前にあった高さへ戻す。
    # 進行中の判定は打ち切らない。戻す先は判定のたびに決めるので、次の判定から忘れた後の動きになる。
    def forget : ManualResult
      return ManualResult.new(ManualOutcome::NothingToForget) unless @remembered_height || @remembered_zero

      @remembered_height = nil
      @remembered_zero = nil
      @remembered_session = 0_i64
      Log.info { "覚えた高さを忘れた" }
      ManualResult.new(ManualOutcome::Forgotten)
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

      settle_manually
      ManualResult.new(ManualOutcome::Restored, delta)
    end

    # 手動で高さを決めたら、復帰後の自動の判定を打ち切る。
    #
    # 落ち着くのを待っている間に手動で戻した場合、判定を残すと、
    # ロスト前の基準位置との差を見つけて、利用者が選んだ高さを書き直してしまう。
    private def settle_manually : Nil
      return unless @phase.settling?

      @phase = Phase::Tracking
      @zero_baseline = nil
      @baseline = nil
      @recovered_at = nil
      @attempts = 0
      @moved_before = false
      @motion.clear
      Log.info { "手動で高さを決めたため、復帰後の自動の判定を打ち切る" }
    end

    private def reset : Nil
      @phase = Phase::Idle
      @window.clear
      @zero_window.clear
      @connected_at = nil
      @session = 0_i64
      @zero_baseline = nil
      @baseline = nil
      @lost_at = nil
      @recovered_at = nil
      @attempts = 0
      @lost_count = 0
      @counted = false
      @relost = false
      @moved_before = false
      @motion.clear
    end

    private def current_sample : HmdSample?
      return nil unless @repository.available?

      sample = @repository.hmd_sample
      sample if sample && sample.tracked?
    end

    private def start_tracking(now : Time::Instant, sample : HmdSample) : Nil
      @phase = Phase::Tracking
      clear_windows
      push(now, sample)
    end

    # 位置を窓へ足す。基準位置を足せたら、その値を返す。
    private def push(now : Time::Instant, sample : HmdSample) : ZeroPose?
      oldest = now - WINDOW
      @window << Sample.new(now, sample.position)
      @window.reject! { |entry| entry.at < oldest }

      # 使えない値は溜めない。溜めると、それをロスト前の基準位置として覚えることがある。
      pose = @repository.zero_pose
      pose = nil unless pose && pose.plausible?
      @zero_window << ZeroSample.new(now, pose) if pose
      @zero_window.reject! { |entry| entry.at < oldest }
      pose
    end

    private def clear_windows : Nil
      @window.clear
      @zero_window.clear
    end

    # 窓は消さない。ロストが MIN_LOST に満たなければ、同じ窓へ続けて溜める。
    private def lose(now : Time::Instant, sample : HmdSample) : Nil
      cutoff = now - MARGIN
      before = zero_sample_before(cutoff)
      @zero_baseline = before.try(&.pose)
      @baseline = position_between(now - WINDOW, cutoff)
      # ロスト前の値に選んだ基準位置から後に、滑らかな動きがあったかを見る。
      # 利用者がプレイスペースを動かしている最中に失った場合、復帰後に見つかる差はその操作の続きである。
      tail = @zero_window.select { |entry| entry.at > cutoff }
      tail.unshift(before) if before
      @moved_before = Motion.gradual?(tail)
      @motion.clear
      @lost_at = now
      @attempts = 0
      @counted = false
      @relost = false
      @phase = Phase::Lost
      Log.debug { "HMD がトラッキングを失った (tracking result #{sample.tracking_result})" }
    end

    # ロストが MIN_LOST を過ぎたら、回数とログに数える。
    private def count_loss(now : Time::Instant, sample : HmdSample) : Nil
      return if @counted || @relost
      lost_at = @lost_at
      return if lost_at && now - lost_at < MIN_LOST

      count_loss
      Log.info { "HMD がトラッキングを失った (tracking result #{sample.tracking_result})" }
    end

    private def count_loss : Nil
      return if @counted || @relost

      @counted = true
      @lost_count += 1
    end

    private def recover(now : Time::Instant, sample : HmdSample) : Nil
      @lost_for = @lost_at.try { |lost_at| now - lost_at } || Time::Span.zero
      if !@relost && @lost_for < MIN_LOST
        resume(now, sample)
        return
      end

      # ちょうど MIN_LOST で戻ったロストは、失っている間の拍では数えていない。
      count_loss
      # 手動で戻すときの戻し先は、判定するロストの前の高さにする。
      @last_baseline_height = @baseline.try(&.y) || @last_baseline_height
      wait_for_settle(now)
      feed(now, push(now, sample))
    end

    # MIN_LOST に満たないロストから戻った。判定せず、位置を溜める段階へ戻る。
    #
    # 短いロストは、トラッキングできていた間と同じに扱う。間に基準位置が変わっていても、ここでは戻さない。
    # 窓には変わる前の値が残るので、1 秒以内に長いロストが続けば、その判定で戻す対象になる。
    # ロストの直前に変わった基準位置を、そのロストによる変化として扱うのと同じ規則である。
    # 変わったことはログへ残す。短いロストで高さが変わる環境があれば、この行でそれが分かる。
    private def resume(now : Time::Instant, sample : HmdSample) : Nil
      before = @zero_window.last?.try(&.pose)
      @phase = Phase::Tracking
      @zero_baseline = nil
      @baseline = nil
      @moved_before = false
      after = push(now, sample)
      Log.debug { "#{MIN_LOST.total_seconds} 秒に満たないロストのため判定しない (#{@lost_for.total_milliseconds.round.to_i} ms)" }
      return unless before && after

      delta = -after.lift_from(before)
      return if delta.abs < @settings.min_correction
      Log.info do
        "#{MIN_LOST.total_seconds} 秒に満たないロストの間に、基準位置による高さが #{signed(delta)} m 変わった。" \
        "短いロストは判定しない"
      end
    end

    # 落ち着くのを待っている間にまた失った。
    #
    # ロスト前の基準位置は固定したままにする。待っている間の値で置き換えると、
    # ずれた後の高さを「元の高さ」として覚えることになる。
    private def lose_again(now : Time::Instant) : Nil
      clear_windows
      @motion.gap
      @relost = true
      @phase = Phase::Lost
      Log.debug { "落ち着く前にまたトラッキングを失った" }
    end

    # 復帰してからの基準位置の動きへ 1 拍ぶんを足す。
    #
    # 読めなかった拍では何も足さない。次に読めた値とは間が空くので、その差は続けて動いた拍に数えない。
    private def feed(now : Time::Instant, pose : ZeroPose?) : Nil
      @motion.feed(ZeroSample.new(now, pose)) if pose
    end

    private def wait_for_settle(now : Time::Instant, wait : Time::Span = @settings.settle) : Nil
      @recovered_at = now
      @wait = wait
      clear_windows
      @motion.gap
      @phase = Phase::Settling
    end

    private def settle(now : Time::Instant, sample : HmdSample) : Nil
      feed(now, push(now, sample))
      recovered_at = @recovered_at
      return if recovered_at && now - recovered_at < @wait

      judge(now)
    end

    private def judge(now : Time::Instant) : Nil
      recent = @zero_window.select { |entry| entry.at >= now - MARGIN }.map(&.pose)
      baseline = @zero_baseline
      current = recent.last?
      @hmd_delta = hmd_delta(now)
      unless baseline && current
        finish(Outcome::NoBaseline)
        return
      end

      # 基準位置がまだ動いている。止まってから比べる。
      return unless recent.all? { |pose| pose.lift_from(current).abs < STABLE_EPSILON }

      # 戻す先は、ロスト前の基準位置である。記憶があれば、高さだけを記憶したときの値にする。
      # 水平の位置と向きに記憶を使わないのは、記憶した後でプレイスペースを横へ動かす操作を受け入れるためである。
      goal = remembered_goal
      target = goal ? baseline.at_height_of(goal) : baseline

      # 原点が上がると低く見える。記録は、見える高さの向きで扱う。
      # change はロストの間に変わった量、delta は戻す先との差である。記憶が無ければ 2 つは同じ値になる。
      # 戻す先はロスト前の基準位置と高さだけが違うので、水平の距離はどちらから測っても同じである。
      change = -current.lift_from(baseline)
      delta = -current.lift_from(target)
      horizontal = current.horizontal_distance_from(baseline)
      minimum = @settings.min_correction

      # 書き直した後の確認では、戻す先に届いたかを見る。
      if @attempts > 0 && delta.abs < minimum && horizontal < minimum
        finish(Outcome::Corrected, *@corrected)
        return
      end

      # 書き直す前は、ロストの間に変わったかを見る。記憶した高さと違っていても、変わっていなければ書かない。
      # トラッキングできている間の変化は、利用者の操作として受け入れてある。
      if @attempts == 0 && change.abs < minimum && horizontal < minimum
        finish(Outcome::Unchanged, change, horizontal)
        return
      end

      # 利用者が動かした位置は、設定に依らず戻さない。観察だけの設定でも、ずれとは記録しない。
      if @moved_before || @motion.gradual?
        finish(Outcome::Moved, change, horizontal)
        return
      end

      # ロストの間に高さだけが変わったが、変わった先が記憶した高さだった。書き直すものが無い。
      if delta.abs < minimum && horizontal < minimum
        Log.info { "ロストの間に基準位置による高さが #{signed(change)} m 変わったが、記憶した高さとの差は下限に満たない" }
        finish(Outcome::Unchanged, delta, horizontal)
        return
      end

      if delta.abs > @settings.max_correction || horizontal > @settings.max_correction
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

      unless move_to(target)
        finish(Outcome::WriteFailed, delta, horizontal)
        return
      end

      @corrected = {delta, horizontal} if @attempts == 0
      @attempts += 1
      Log.info do
        "基準位置を書き直した（#{@attempts} 回目）。戻ったかを確かめる: " \
        "基準位置による高さの差 #{signed(delta)} m、基準位置の水平の差 #{signed(horizontal)} m"
      end
      # 書いた値で基準位置が変わったかは、読み直すまで分からない。確かめてから記録する。
      wait_for_settle(now, @attempts == 1 ? VERIFY_AFTER : @settings.settle)
    end

    # 自動で戻すときの戻し先にする、記憶した基準位置。使えなければ nil を返し、ロスト前の高さへ戻す。
    #
    # 記憶した後で SteamVR へつなぎ直していたら使わない。
    # 再起動やルームセットアップのやり直しで、生のトラッキング空間が変わっていることがある。
    # 変わる前の空間で覚えた基準位置へ合わせると、床を誤った高さへ書き直す。
    # HMD の高さの記憶は残す。スタンディング空間での値なので、手動の復元にはそのまま使える。
    private def remembered_goal : ZeroPose?
      @remembered_zero if @remembered_session == @repository.session
    end

    # このロストについての判定を終え、位置を溜める段階へ戻る。
    #
    # 窓は残す。復帰後に溜めた値は、次のロスト前の値にそのまま使える。
    private def finish(outcome : Outcome, delta : Float64 = 0.0, horizontal : Float64 = 0.0) : Nil
      add_record(outcome, delta, horizontal)
      @phase = Phase::Tracking
    end

    private def add_record(outcome : Outcome, delta : Float64, horizontal : Float64) : Nil
      record = Record.new(@clock.call, outcome, @lost_for, delta, horizontal)
      @history << record
      @history.shift if @history.size > HISTORY_LIMIT

      hmd = @hmd_delta.try { |value| "#{signed(value)} m" } || "不明"
      detail = "ロスト #{@lost_for.total_seconds.round(1)} 秒、基準位置による高さの差 #{signed(delta)} m、" \
               "基準位置の水平の差 #{signed(horizontal)} m、HMD の高さの差 #{hmd}"
      case outcome
      in .unchanged?
        if (@hmd_delta || 0.0).abs >= @settings.min_correction
          Log.info { "復帰した。基準位置は変わらず、HMD の位置だけが変わっている。基準位置には触れない: #{detail}" }
        else
          Log.info { "復帰した。基準位置は変わっていない: #{detail}" }
        end
      in .moved?
        Log.info { "復帰した。基準位置が変わっているが、滑らかに動いていたため、利用者の操作と見て書き込まない: #{detail}" }
      in .observed?
        Log.info { "復帰した。基準位置がずれているが、観察だけの設定のため書き込まない: #{detail}" }
      in .corrected?
        Log.info { "復帰した。基準位置を戻した（書き直し #{@attempts} 回）: #{detail}" }
      in .not_sleeping?
        Log.info { "復帰した。基準位置がずれているが、睡眠モードではないため書き込まない: #{detail}" }
      in .out_of_range?
        Log.warn { "復帰した。ずれが上限 #{@settings.max_correction} m を超えているため書き込まない: #{detail}" }
      in .no_baseline?
        Log.info { "復帰した。ロストの前か復帰の後に基準位置を読めなかったため比べられない: #{detail}" }
      in .write_failed?
        Log.error { "復帰した。基準位置がずれているが、書き直せなかった: #{detail}" }
      in .gave_up?
        Log.warn { "復帰した。#{MAX_ATTEMPTS} 回書き直しても基準位置が戻らないため打ち切る: #{detail}" }
      end
      @on_record.call(record)
    end

    # 基準位置を動かして、HMD の高さを delta だけ下げる。
    private def shift(delta : Float64) : Bool
      rewrite { |pose| pose.raised(delta) }
    end

    # 基準位置を target へ書き換える。
    private def move_to(target : ZeroPose) : Bool
      rewrite { target }
    end

    # 今の基準位置を読み、ブロックが返した値へ書き換える。
    #
    # 書く値が今の値に依らないときも、先に読む。読み取りは作業用の値を今の値へ戻すので、
    # 読まずに確定すると、プレイエリアの境界などを古い作業用の値で上書きしうる。
    private def rewrite(& : ZeroPose -> ZeroPose) : Bool
      pose = @repository.zero_pose
      return false unless pose

      unless pose.plausible?
        Log.error { "読んだ基準位置が異常な値のため書き直さない: #{pose}" }
        return false
      end

      updated = yield pose
      # 元の値をログへ残す。書き直しは SteamVR の設定として確定するため、
      # 誤って動かしたときに手で戻す材料が要る。
      Log.info { "基準位置を書き直す: #{pose} -> #{updated}" }
      return false unless @repository.write_zero_pose(updated)

      # 書き直す前の値は窓に残さない。残すと、次のロスト前の値に古い高さが混ざる。
      clear_windows
      true
    end

    # 窓のうち、指定した時刻より前で最も新しい基準位置。
    #
    # 溜め始めた直後で、その時刻より前の値が無ければ、最も古い値を返す。
    # 自分で書き直した直後がこれにあたり、窓には書き直した後の値しか無い。
    private def zero_sample_before(cutoff : Time::Instant) : ZeroSample?
      older = @zero_window.select { |entry| entry.at <= cutoff }
      older.last? || @zero_window.first?
    end

    # ロスト前と比べた HMD の高さの差。どちらかを測れていなければ nil を返す。
    private def hmd_delta(now : Time::Instant) : Float64?
      baseline = @baseline
      current = position_between(now - MARGIN, now)
      current.y - baseline.y if baseline && current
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
