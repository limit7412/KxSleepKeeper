require "./models"

module Height
  # HMD の姿勢の読み取りと、基準位置の読み書きの境界。
  # 実装は openvr_repository.cr が OpenVR の呼び出しで提供する。
  abstract class Repository
    # SteamVR につながっていて、以降の呼び出しが有効か。
    abstract def available? : Bool

    # SteamVR へつなぎ直すたびに変わる番号。
    # 変わったら、それまでに測った高さは別の起動のものとして捨てる。
    abstract def session : Int64

    # スタンディング空間での HMD の今の姿勢。取れなければ nil を返す。
    abstract def hmd_sample : HmdSample?

    # 今の基準位置。読めなければ nil を返す。
    abstract def zero_pose : ZeroPose?

    # 基準位置を書き換えて確定する。確定できたかを返す。
    #
    # 直前の zero_pose で読んだ値を元にしたものを渡す。
    # 確定は基準位置のほかの設定（プレイエリアの境界など）も一緒に書くため、
    # 読んでいない状態から書くと、古い作業用の値でそれらを上書きしうる。
    abstract def write_zero_pose(pose : ZeroPose) : Bool
  end
end
