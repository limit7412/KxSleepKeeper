# 足の向きのアンカーのコンテキスト。
#
# Standable が推定する腰と足のトラッカーは、寝ている間に体ごと向きを変えることがある。
# このコンテキストは、利用者が決めた時点の向きを覚え、その向きへ戻し続ける。
# 姿勢を書き換えるのは SteamVR に読み込まれるドライバで、ここはそのドライバへ指示を出す。
module Anchor
  # 固定の方式。値はドライバとの通信でそのまま使う。
  enum Mode
    # 向きだけを固定する。位置と姿勢は元の推定に従う。
    Direction = 1
    # 固定した時点の姿勢をそのまま保つ。
    Freeze = 2
  end

  # 固定の対象になる機器の役割。値はドライバとの通信でそのまま使う。
  enum Role
    # 胸。頭を軸に、腰と一緒に回す。
    Torso = 1
    # 腰。頭から見た向きの基準になる。
    Hips = 2
    # 膝。腰を軸に、足と一緒に回す。
    Leg = 3
    # 足。腰から見た向きの基準になる。
    Foot = 4
  end

  # SteamVR が知っている機器 1 つ。
  record Device, index : Int32, serial : String, tracking_system : String, connected : Bool

  # 固定の対象にする機器と、その役割。
  record Target, index : Int32, role : Role

  # スタンディング空間での位置。単位はメートル、y が上である。
  record Point, x : Float64, y : Float64, z : Float64 do
    def finite? : Bool
      x.finite? && y.finite? && z.finite?
    end
  end

  # 姿勢の判定と、固定方向を合わせるために読む、体の位置。
  # 追跡できている機器が 1 つも無い部位は nil にする。
  record Body, head : Point?, hips : Point?, feet : Point?

  # ドライバが返す固定の状態。
  enum DriverState
    Idle      = 0
    Anchored  = 1
    Releasing = 2
  end

  # 向きの補正 1 段の状態。角度はラジアンである。
  record Stage, reference : Float64, current : Float64, correction : Float64, weight : Float64

  # 対象の機器 1 つの状態。age_ms は、姿勢が最後にドライバを通ってからのミリ秒である。
  # 一度も通っていなければ nil にする。
  record DeviceStatus, index : Int32, role : Role?, age_ms : UInt32?

  # ドライバの応答。
  record DriverStatus,
    result : UInt32,
    state : DriverState,
    mode : Mode?,
    # 差し替えに成功した関数を表すビット。0 なら、姿勢が 1 つもドライバを通らない。
    hooks : UInt32,
    # ドライバを通った姿勢の数。
    updates : UInt64,
    gain : Float64,
    stage1 : Stage,
    stage2 : Stage,
    head : Int32,
    head_age_ms : UInt32?,
    devices : Array(DeviceStatus)

  # ドライバとつながっているか。
  enum Link
    # まだ確かめていない。
    Unknown
    # ドライバが応答しない。SteamVR に入っていないか、SteamVR が動いていない。
    Missing
    # 応答はあるが、通信の形式の版が合わない。
    Incompatible
    Ready
  end

  record Settings,
    enabled : Bool = true,
    mode : Mode = Mode::Direction,
    # 睡眠モードに入ったら自動で固定し、抜けたら解除するか。
    follow_sleep : Bool = true,
    # 対象にする機器のトラッキングシステムの名前。
    tracking_system : String = "standable",
    # 横になったら自動で固定し、起き上がったら解除するか。
    auto_lie : Bool = false,
    # 固定するときに基準にする向き。スタンディング空間で、頭から足を見た水平の向き（ラジアン）である。
    # nil なら、固定する時点の姿勢を基準にする。
    direction : Float64? = nil,
    # 横になってから固定するまでに待つ長さ。
    lie_after : Time::Span = 30.seconds

  # 操作の結末。
  enum Outcome
    Anchored
    Released
    # 固定していないので、解除することが無い。
    NotAnchored
    # 設定で無効にしている。
    Disabled
    # SteamVR につながっていない。
    NotConnected
    DriverMissing
    DriverIncompatible
    # ドライバは応答するが、姿勢を差し替える関数を 1 つも掴めていない。
    HookMissing
    # 対象の機器（腰のトラッカー）が見つからない。
    NoTrackers
    # HMD の姿勢がドライバを通っていない。
    NoHead
    # 腰のトラッカーの姿勢がドライバを通っていない。
    NoHips
    # ドライバが指示を受け付けなかった。
    Rejected

    def success? : Bool
      anchored? || released?
    end
  end

  # 操作のきっかけ。
  enum Reason
    # 利用者の操作（トレイ、ダッシュボード、ボタンの長押し）。
    Manual
    # 睡眠モードの切り替わり。
    Sleep
    # 横になった、または起き上がった。
    Posture
    # ドライバの側で固定が外れていた。
    Driver
    # 常駐アプリの終了。
    Shutdown
  end

  # 固定の状態が変わったこと、または操作が失敗したことの知らせ。
  # saved は、決めておいた固定方向を基準にして固定したかである。
  record Event, outcome : Outcome, reason : Reason, mode : Mode, targets : Array(Target), saved : Bool = false
end
