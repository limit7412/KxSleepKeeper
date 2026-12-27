require "./models"

module Marker
  # 体の位置の読み取りと、VR 空間へ板を出す境界。
  # 実装は openvr_repository.cr が OpenVR の呼び出しで提供する。
  abstract class Repository
    # スタンディング空間での頭、腰、足の位置。
    #
    # hips と feet は機器の番号で、複数あれば位置の平均を返す。
    # 追跡できている機器が 1 つも無い部位は nil にする。
    abstract def body(hips : Array(Int32), feet : Array(Int32)) : Body

    # 板を出す。pixels は RGBA で、上の行から並ぶ。出せたかを返す。
    abstract def show(pixels : Bytes, width : Int32, height : Int32, placement : Placement) : Bool

    # 板の濃さを変える。0 で見えなくなる。
    abstract def fade(alpha : Float64) : Nil

    abstract def hide : Nil
  end
end
