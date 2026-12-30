# 体の上の矢印のコンテキスト。
#
# 固定した向きを、VR 空間に置いた 1 枚の板の矢印で数秒だけ見せる。
# 見るためのもので、操作は受け付けない。
module Marker
  # スタンディング空間での位置。単位はメートル、y が上である。
  record Point, x : Float64, y : Float64, z : Float64 do
    def finite? : Bool
      x.finite? && y.finite? && z.finite?
    end
  end

  # 板の置き方。matrix は板からスタンディング空間への変換（3 行 4 列、行優先）である。
  record Placement, matrix : StaticArray(Float32, 12), width_m : Float32

  # 矢印を置くために読む、体の位置。
  record Body, head : Point?, hips : Point?, feet : Point?
end
