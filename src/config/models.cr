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

  # 設定ファイル全体。
  #
  # 機能ごとの設定は、機能を足すときにセクションとして足す。
  # 既定値を持たせておけば、古い設定ファイルに無いキーは既定値で読まれる。
  class Root
    include JSON::Serializable

    property steamvr : SteamVRSection = SteamVRSection.new
    property update : UpdateSection = UpdateSection.new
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

    # 知らせ済みの版の記録だけを差し替えた新しいスナップショットを返す。
    def with_update_notified(tag : String) : Root
      copy = dup_snapshot
      copy.update.notified_version = tag
      copy
    end
  end
end
