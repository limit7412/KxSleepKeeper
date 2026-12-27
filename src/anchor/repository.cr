require "./models"

module Anchor
  # ドライバへ要求を送り、応答を受け取る境界。
  # 実装は pipe_link.cr が名前付きパイプで提供する。
  abstract class DriverLink
    # 要求を 1 つ送り、応答を返す。ドライバが応答しなければ nil を返す。
    #
    # 主ループから呼ぶので、長く待たない。
    abstract def call(request : Bytes) : Bytes?
  end

  # SteamVR が知っている機器を読む境界。
  # 実装は openvr_directory.cr が OpenVR の呼び出しで提供する。
  abstract class DeviceDirectory
    # SteamVR につながっていて、以降の呼び出しが有効か。
    abstract def available? : Bool

    # つながっている機器の一覧。
    abstract def devices : Array(Device)
  end
end
