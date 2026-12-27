require "../steamvr/repository"
require "./models"

module Input
  alias Hand = SteamVR::Hand

  # コントローラーの状態の読み取りと、振動の境界。
  # 実装は openvr_repository.cr が OpenVR の呼び出しで提供する。
  abstract class Repository
    # その手のコントローラーで押されているボタン。ビットの位置が EVRButtonId である。
    # コントローラーが無いか、読めなければ nil を返す。
    abstract def buttons(hand : Hand) : UInt64?

    # その手のコントローラーを 1 回だけ短く震わせる。
    abstract def pulse(hand : Hand) : Nil
  end
end
