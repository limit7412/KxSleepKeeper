require "json"

# 設定コンテキスト。
# 設定ファイルの構造、検証、読み書きを担う。
module Config
  # SteamVR への自動起動の登録の記録。
  # 利用者が編集する項目ではなく、アプリ自身が書き戻す。
  class SteamVRSection
    include JSON::Serializable

    property auto_launch_registered : Bool = false
    property last_exe_path : String = ""

    # 自動起動の登録について一度でも決着がついたか。
    # 初回の自動登録を「設定ファイルが無いこと」で判断すると、
    # SteamVR を起動していない初回実行で設定ファイルだけができた場合に、
    # 一度も登録しないまま二度と登録を試さなくなる。
    # 逆に登録状態だけを見ると、利用者が解除した後で毎回登録し直してしまう。
    # そのため「決着がついたか」を別に持つ。
    property auto_launch_configured : Bool = false

    def initialize
    end
  end

  # 更新の確認の設定。
  class UpdateSection
    include JSON::Serializable

    property check_enabled : Bool = true

    # 追うチャンネル。"stable" は安定版だけ、"test" はプレリリースも見る。
    property channel : String = "stable"

    # バルーンで知らせ済みの版のタグ。
    #
    # アプリが書き込む記録であり、利用者が編集する項目ではない。
    # 起動のたびに知らせ直さないために残す。本体は SteamVR の自動起動で立ち上がるため、
    # 覚えておかないと VR を始めるたびに同じ更新のバルーンが出る。
    property notified_version : String = ""

    def initialize
    end
  end

  # SteamVR のダッシュボードのタブの設定。
  class DashboardSection
    include JSON::Serializable

    # タブを出すか。タブには状態と直近の記録、高さの手動の操作を出す。
    property enabled : Bool = true

    def initialize
    end
  end

  # 高さの保護の設定。
  #
  # 数値の既定値のうち、待つ秒数は一晩の記録を見て決めた。下限と上限は仮の値である。
  class HeightSection
    include JSON::Serializable

    # 動かし方。"off" は何もしない。"observe" はロストと復帰を記録するだけで、
    # SteamVR へは何も書かない。"restore" はロストから復帰するまでの間に
    # 基準位置の高さが変わっていれば書き直す。
    #
    # 既定は "observe" にしてある。書き直しは SteamVR の設定として確定するため、
    # どれだけずれるかを記録で確かめる前に、黙って書く動きを既定にはしない。
    property mode : String = "observe"

    # 復帰してから基準位置を比べるまでに待つ秒数。
    #
    # SteamVR は復帰のときにも基準位置を読み直すので、それが済むのを待つ。
    # トラッキングの乱れが 2 秒ほど続いた記録があり、それより長くしてある。
    property settle_seconds : Float64 = 5.0

    # これより小さいずれ（メートル）は直さない。
    property min_correction_m : Float64 = 0.05

    # これより大きいずれ（メートル）は直さない。読み取りが異常な値を返したと見る。
    property max_correction_m : Float64 = 3.0

    def initialize
    end
  end

  # OyasumiVR 連携の設定。
  class SleepOyasumiVR
    include JSON::Serializable

    # 有効にすると、OyasumiVR の睡眠モードの間だけ高さを自動で戻す。
    property enabled : Bool = false

    # 睡眠モードを読みに行く間隔。
    # 切り替えに追従するまでの遅れはこの長さまでになる。
    property poll_interval_s : Int32 = 5

    def initialize
    end
  end

  # XSOverlay へ出す通知の設定。
  class XSOverlaySection
    include JSON::Serializable

    # 高さを戻したことと、手動の操作の結末を XSOverlay へ出すか。
    # XSOverlay が動いていなければ何も起こらない。
    property enabled : Bool = true

    # XSOverlay の WebSocket API のポート。XSOverlay の設定で変えた場合に合わせる。
    property port : Int32 = 42070

    def initialize
    end
  end

  # 睡眠中かを判断する入力の設定。入力ごとに項目を持つ。
  class SleepSection
    include JSON::Serializable

    property oyasumivr : SleepOyasumiVR = SleepOyasumiVR.new

    def initialize
    end
  end

  # 足の向きのアンカーの設定。
  #
  # 姿勢を書き換えるのは SteamVR に入れるドライバである。
  # ドライバを入れていなければ、ここを有効にしていても何も起きない。
  class AnchorSection
    include JSON::Serializable

    property enabled : Bool = true

    # 固定の方式。"direction" は向きだけを固定し、位置と姿勢は元の推定に従う。
    # "freeze" は固定した時点の姿勢をそのまま保つ。
    property mode : String = "direction"

    # OyasumiVR の睡眠モードに入ったら自動で固定し、抜けたら解除するか。
    # sleep.oyasumivr.enabled が真のときだけ働く。
    property follow_sleep : Bool = true

    # 対象にする機器のトラッキングシステムの名前。
    property tracking_system : String = "standable"

    # 固定したときに体の上へ矢印を出す秒数。0 にすると出さない。
    property marker_seconds : Float64 = 5.0

    # 横になったら自動で固定し、起き上がったら解除するか。
    #
    # 既定は切ってある。入れている間は、寝転んで話しているだけでも固定される。
    property auto_lie : Bool = false

    # 横になってから固定するまでに待つ秒数。
    #
    # 10 秒では、HMD を外して置いている間に傾きが境目を短く越えただけで固定された記録がある。
    property lie_seconds : Float64 = 30.0

    # 自動で固定するときに基準にする向き（度）。ダッシュボードの「固定方向を設定」で決める。
    #
    # スタンディング空間で、頭から足を見た水平の向きである。+Z（プレイスペースの後ろ）を 0 とし、上から見て反時計回りに増える。
    # 決めていなければ null で、固定する時点の姿勢を基準にする。
    # プレイスペースを回したら、決め直す必要がある。
    property direction_deg : Float64? = nil

    def initialize
    end
  end

  # ボタンの長押しの設定。
  #
  # 既定のボタンは、実機で確かめたものではない。
  class LongPressSection
    include JSON::Serializable

    property enabled : Bool = true

    # 見るボタン。"system" / "application_menu" / "grip" / "a" / "touchpad" / "trigger" のいずれか。
    property button : String = "a"

    # どの手で押すか。"left" / "right" / "either" / "both" のいずれか。
    # 既定は両手の同時押しにしてある。寝ている間に片手が偶然押し続ける場合を除くためである。
    property hands : String = "both"

    # 押し続ける秒数。
    property hold_seconds : Float64 = 2.0

    # 結果を振動で返すか。
    property haptics : Bool = true

    def initialize
    end
  end

  # コントローラーの入力の設定。
  class InputSection
    include JSON::Serializable

    property long_press : LongPressSection = LongPressSection.new

    def initialize
    end
  end

  # 設定ファイル全体。
  #
  # 機能ごとの設定は、機能を足すときにセクションとして足す。
  # 既定値を持たせておけば、古い設定ファイルに無いキーは既定値で読まれる。
  class Root
    include JSON::Serializable

    property steamvr : SteamVRSection = SteamVRSection.new
    property update : UpdateSection = UpdateSection.new
    property height : HeightSection = HeightSection.new
    property sleep : SleepSection = SleepSection.new
    property dashboard : DashboardSection = DashboardSection.new
    property anchor : AnchorSection = AnchorSection.new
    property input : InputSection = InputSection.new
    property xsoverlay : XSOverlaySection = XSOverlaySection.new
    property log_level : String = "info"
    # UI の言語。"auto" は OS の表示言語に従う。反映は次回の起動時である。
    property language : String = "auto"

    def initialize
    end

    # 設定ファイルが存在しないときに書き出す初期設定。
    def self.default : Root
      Root.new
    end

    # 設定スナップショットの複製。
    # 反映はスナップショットの差し替えで行うため、部分的な書き換えは複製に対して行う。
    def dup_snapshot : Root
      Root.from_json(to_json)
    end

    # SteamVR 登録の記録だけを差し替えた新しいスナップショットを返す。
    def with_steamvr(registered : Bool, exe_path : String, configured : Bool = true) : Root
      copy = dup_snapshot
      copy.steamvr.auto_launch_registered = registered
      copy.steamvr.last_exe_path = exe_path
      copy.steamvr.auto_launch_configured = configured
      copy
    end

    # 固定方向だけを差し替えた新しいスナップショットを返す。
    def with_anchor_direction(degrees : Float64?) : Root
      copy = dup_snapshot
      copy.anchor.direction_deg = degrees
      copy
    end

    # 横になったら自動で固定するかだけを差し替えた新しいスナップショットを返す。
    def with_anchor_auto_lie(enabled : Bool) : Root
      copy = dup_snapshot
      copy.anchor.auto_lie = enabled
      copy
    end

    # 高さの保護の動かし方だけを差し替えた新しいスナップショットを返す。
    def with_height_mode(mode : String) : Root
      copy = dup_snapshot
      copy.height.mode = mode
      copy
    end

    # 知らせ済みの版の記録だけを差し替えた新しいスナップショットを返す。
    def with_update_notified(tag : String) : Root
      copy = dup_snapshot
      copy.update.notified_version = tag
      copy
    end
  end
end
