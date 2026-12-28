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

    # スタンディング空間での頭、腰、足の位置。
    #
    # hips と feet は機器の番号で、複数あれば位置の平均を返す。
    # 追跡できている機器が 1 つも無い部位は nil にする。
    abstract def body(hips : Array(Int32), feet : Array(Int32)) : Body

    # 「生のトラッキング空間での向き − スタンディング空間での向き」（ラジアン）。
    # スタンディング空間で覚えた固定方向を、ドライバへ渡す向きへ直すのに使う。読めなければ nil を返す。
    abstract def raw_yaw_offset : Float64?
  end
end
