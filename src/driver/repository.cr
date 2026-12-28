require "./models"

module Driver
  # 本体が持っているドライバのファイルを読む境界。
  # 実装は resource_bundle.cr が、実行ファイルのリソースから提供する。
  abstract class Bundle
    # 書き出すファイルの一式。持っていなければ nil を返す。
    abstract def files : Array(BundledFile)?
  end

  # SteamVR へのドライバの登録を読み書きする境界。
  # 実装は vrpath_registry.cr が、SteamVR の設定ファイルと付属の vrpathreg で提供する。
  abstract class Registry
    # 登録を読み書きできるか。SteamVR が入っていなければ偽を返す。
    abstract def available? : Bool

    # 登録してあるドライバのフォルダ。ほかのアプリのドライバも含む。
    abstract def drivers : Array(String)

    # フォルダを登録する。できたかを返す。
    abstract def add(path : String) : Bool

    # フォルダの登録を外す。できたかを返す。
    abstract def remove(path : String) : Bool
  end
end
