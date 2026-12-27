# 高さの保護コンテキスト。
#
# HMD がトラッキングを失って復帰したときに、プレイスペースの高さがずれていれば元へ戻す。
# 「元」は保存した値ではなく、ロストの直前に HMD があった高さとする。
# 寝ている間は頭がほとんど動かないので、復帰した後も HMD が同じ高さに見えていれば、
# プレイスペースは動いていないと言える。
module Height
  # 動かし方。
  enum Mode
    # 何もしない。
    Off
    # ロストと復帰を見て、戻すべき量を記録するだけにする。SteamVR へは何も書かない。
    Observe
    # 復帰した後、高さがずれていれば基準位置を書き直す。
    Restore
  end

  # スタンディング空間での位置。単位はメートル、y が上である。
  struct Position
    getter x : Float64
    getter y : Float64
    getter z : Float64

    def initialize(@x : Float64, @y : Float64, @z : Float64)
    end

    # 水平面での距離。高さの差は含めない。
    def horizontal_distance(other : Position) : Float64
      Math.sqrt((x - other.x) ** 2 + (z - other.z) ** 2)
    end

    def finite? : Bool
      x.finite? && y.finite? && z.finite?
    end
  end

  # ある時点の HMD の姿勢から、高さの保護が使うものだけを抜き出したもの。
  struct HmdSample
    # ETrackingResult の Running_OK。
    RUNNING_OK = 200

    getter position : Position
    # ETrackingResult の値。ログへ出すために持つ。
    getter tracking_result : Int32
    getter? pose_valid : Bool
    getter? connected : Bool

    def initialize(@position : Position, @tracking_result : Int32, @pose_valid : Bool, @connected : Bool)
    end

    # 位置を信じてよいか。
    #
    # 姿勢の有効フラグだけでは判断しない。Lighthouse のドライバを置き換える openhouse は、
    # ロストの間も最後の姿勢を有効なまま返し、トラッキング結果だけを Running_OutOfRange にする。
    # 有効フラグだけを見ると、その環境ではロストを一度も検知できない。
    def tracked? : Bool
      connected? && pose_valid? && tracking_result == RUNNING_OK && position.finite?
    end
  end

  # スタンディング空間の原点から生のトラッキング空間への変換（3 行 4 列、行優先）。
  # SteamVR が「基準位置」として持つもので、書き換えるとプレイスペース全体が動く。
  struct ZeroPose
    # 平行移動として受け入れる上限。
    #
    # 基準位置の読み取りが数十キロメートル離れた値を返した報告がある。
    # そのような値へ差分を足して書き戻すと、異常な値を確定させることになる。
    MAX_TRANSLATION = 100.0

    getter m : StaticArray(Float32, 12)

    def initialize(@m : StaticArray(Float32, 12))
    end

    def self.identity : ZeroPose
      new(StaticArray[
        1_f32, 0_f32, 0_f32, 0_f32,
        0_f32, 1_f32, 0_f32, 0_f32,
        0_f32, 0_f32, 1_f32, 0_f32,
      ])
    end

    def translation : Position
      Position.new(m[3].to_f64, m[7].to_f64, m[11].to_f64)
    end

    # 書き戻す元として使ってよい値か。
    #
    # 回転の各列が単位ベクトルに近いことと、平行移動が常識的な範囲にあることを見る。
    # SteamVR の起動直後やユニバースが決まる前は、全要素が 0 の行列が返ることがある。
    # それを元にして書き戻すと、Room Setup の結果を 0 で上書きする。
    def plausible? : Bool
      return false unless m.all?(&.finite?)
      return false unless translation.x.abs <= MAX_TRANSLATION &&
                          translation.y.abs <= MAX_TRANSLATION &&
                          translation.z.abs <= MAX_TRANSLATION

      3.times.all? do |column|
        norm = Math.sqrt(m[column].to_f64 ** 2 + m[column + 4].to_f64 ** 2 + m[column + 8].to_f64 ** 2)
        (norm - 1.0).abs <= 0.05
      end
    end

    # スタンディング空間の原点を、スタンディング空間の上向きに delta だけ動かしたもの。
    #
    # 原点が上がると、同じ場所にある HMD はスタンディング空間で delta だけ低く見える。
    # 上向きの軸は生の空間では行列の第 2 列にあたるので、平行移動へその delta 倍を足す。
    def raised(delta : Float64) : ZeroPose
      copy = m
      copy[3] = (m[3].to_f64 + m[1].to_f64 * delta).to_f32
      copy[7] = (m[7].to_f64 + m[5].to_f64 * delta).to_f32
      copy[11] = (m[11].to_f64 + m[9].to_f64 * delta).to_f32
      ZeroPose.new(copy)
    end

    def to_s(io : IO) : Nil
      io << "[" << m.join(", ") { |value| "%.5f" % value } << "]"
    end
  end

  # ロストから復帰した 1 回についての結末。
  enum Outcome
    # 高さは変わっていなかった。
    Unchanged
    # 高さがずれていた。観察だけの設定なので書き込んでいない。
    Observed
    # 高さがずれていたので基準位置を書き直した。
    Corrected
    # 高さがずれていた。睡眠モードではないので書き込んでいない。
    NotSleeping
    # ずれが上限を超えていた。頭が実際に動いたか、異常な値と見て書き込んでいない。
    OutOfRange
    # ロストの前に高さを測れていなかった。比べる相手が無い。
    NoBaseline
    # 基準位置を読めなかったか、書けなかった。
    WriteFailed
    # 書き直しても高さが戻らなかった。回数の上限で打ち切った。
    GaveUp
  end

  # 履歴の 1 件。
  struct Record
    getter at : Time
    getter outcome : Outcome
    # トラッキングを失っていた長さ。
    getter lost_for : Time::Span
    # 復帰後の高さからロスト前の高さを引いたもの。正なら高く見えている。
    getter height_delta : Float64
    # 水平方向に動いた距離。
    getter horizontal_delta : Float64

    def initialize(
      @at : Time,
      @outcome : Outcome,
      @lost_for : Time::Span,
      @height_delta : Float64 = 0.0,
      @horizontal_delta : Float64 = 0.0,
    )
    end
  end

  # 手動の操作の結末。
  enum ManualOutcome
    # 今の高さを覚えた。
    Remembered
    # 覚えた高さへ戻した。
    Restored
    # 覚えた高さと変わらなかった。
    AlreadyThere
    # HMD の位置を取れなかった。SteamVR につながっていないか、トラッキングを失っている。
    NotTracked
    # 戻す先の高さをまだ持っていない。
    NothingRemembered
    # ずれが上限を超えていた。
    OutOfRange
    # 基準位置を読めなかったか、書けなかった。
    WriteFailed
  end

  struct ManualResult
    getter outcome : ManualOutcome
    # Remembered では覚えた高さ、Restored と OutOfRange では戻す量。
    getter value : Float64

    def initialize(@outcome : ManualOutcome, @value : Float64 = 0.0)
    end
  end

  # 動かし方の設定。値の検証は設定コンテキストが済ませている。
  struct Settings
    getter mode : Mode
    # 復帰してから高さを測るまでに待つ長さ。
    getter settle : Time::Span
    # これより小さいずれは直さない。
    getter min_correction : Float64
    # これより大きいずれは直さない。
    getter max_correction : Float64

    def initialize(
      @mode : Mode = Mode::Observe,
      @settle : Time::Span = 2.seconds,
      @min_correction : Float64 = 0.05,
      @max_correction : Float64 = 3.0,
    )
    end
  end
end
