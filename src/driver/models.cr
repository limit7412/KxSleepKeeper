# 足の向きの固定に使う SteamVR ドライバの、導入と取り外しのコンテキスト。
#
# ドライバのファイルは本体の実行ファイルに埋めてある。導入は、それを本体のデータのフォルダへ書き出し、
# そのフォルダを SteamVR へ登録することである。SteamVR はドライバを起動時にしか読み込まないので、
# 導入も取り外しも、反映されるのは次に SteamVR を起動したときになる。
module Driver
  # SteamVR が前提にするフォルダの名前。SteamVR は、この名前から読み込む DLL の名前を決める。
  NAME = "kxsleepkeeper"

  # 書き出すファイル 1 つ。path は、版ごとのフォルダから見た相対パスで、区切りは / である。
  record BundledFile, path : String, content : Bytes

  # SteamVR への登録の様子。
  enum Registration
    # 登録していない。
    None
    # この本体が持つ版を、こちらで書き出したフォルダで登録してある。
    Current
    # こちらで書き出したフォルダを登録してあるが、この本体の版ではないか、ファイルが欠けている。
    Stale
    # ほかの場所のフォルダを登録してある。配布物の zip から手で登録したものがこれにあたる。
    External
  end

  # ある時点の状態。
  record Status,
    registration : Registration,
    # 登録してあるフォルダ。登録していなければ nil。
    path : String?,
    # 本体がドライバのファイルを持っているか。手元でドライバを付けずにビルドした本体は持たない。
    bundled : Bool,
    # SteamVR の設定と登録の道具を見つけられたか。
    steamvr_found : Bool,
    # 登録を変えたあと、SteamVR をまだ起動し直していないか。
    restart_pending : Bool

  # 操作の結末。
  enum Outcome
    Installed
    Removed
    # 登録が無く、取り外すものが無い。
    NotRegistered
    # 本体がドライバのファイルを持っていない。
    NotBundled
    # SteamVR の設定か、登録の道具が見つからない。
    SteamVRNotFound
    # ファイルを書き出せなかった。読み込まれている最中のファイルは上書きできない。
    WriteFailed
    # SteamVR への登録か解除に失敗した。
    RegisterFailed

    def success? : Bool
      installed? || removed?
    end
  end
end
