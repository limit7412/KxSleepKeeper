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

    # その手のコントローラーからスタンディング空間への変換（3 行 4 列、行優先）。
    # コントローラーが無いか、追跡できていなければ nil を返す。
    abstract def pose(hand : Hand) : StaticArray(Float32, 12)?

    # SteamVR のダッシュボードが開いているか。開いている間、コントローラーは画面を指すのに使われている。
    abstract def dashboard_open? : Bool
  end
end
