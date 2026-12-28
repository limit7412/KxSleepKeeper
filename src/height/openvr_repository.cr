require "log"
require "../steamvr/openvr_repository"
require "./ffi"
require "./repository"

module Height
  # OpenVR を呼ぶ Repository 実装。
  #
  # OpenVR の初期化は SteamVR 連携コンテキストが持つ 1 つを使う。
  # HMD の姿勢はそこから受け取り、基準位置の読み書きに使う IVRChaperoneSetup だけを
  # ここで関数テーブルとして受け取る。
  class OpenVRRepository < Repository
    Log = ::Log.for("height")

    # 新しい版を先に試す。
    #
    # 007 は、確定のときに Room Setup で決めた基準点（SetupStanding）を
    # 今の基準位置で上書きするかを引数で選べる。上書きしないほうを選ぶ。
    # このアプリが動かすのは寝ている間の高さであり、Room Setup の結果まで変える理由が無い。
    #
    # 006 しか持たない SteamVR では、その選択ができない。
    VERSIONS = {"IVRChaperoneSetup_007", "IVRChaperoneSetup_006"}

    def initialize(@openvr : SteamVR::OpenVRRepository)
      @table = Pointer(LibChaperoneSetup::FnTable).null
      # 受け取った関数テーブルが 007 のものか。確定の引数の数が変わる。
      @setup_standing_aware = false
      # 関数テーブルを受け取ったときの初期化の番号。変わっていたら取り直す。
      @table_session = 0_i64
      # 直前の読み取りが失敗したか。失敗が続く間、同じ警告を書き続けないために持つ。
      @read_failed = false
    end

    def available? : Bool
      @openvr.opened?
    end

    def session : Int64
      @openvr.session
    end

    def hmd_sample : HmdSample?
      pose = @openvr.hmd_pose
      return nil unless pose

      matrix = pose.matrix
      HmdSample.new(
        Position.new(matrix[3].to_f64, matrix[7].to_f64, matrix[11].to_f64),
        pose.tracking_result,
        pose.valid?,
        pose.connected?,
      )
    end

    # 作業用の値を今の値へ戻してから読む。
    #
    # 作業用の値は、確定するまで今の値と別に保たれる。
    # 戻さずに読むと、以前に書きかけた値や、ほかの設定の古い値が残っていることがある。
    # ほかのアプリが基準位置を変えても、戻さない限り作業用の値には現れない。
    #
    # 高さの保護は、トラッキングできている間これを 100 ミリ秒ごとに呼ぶ。
    def zero_pose : ZeroPose?
      table = resolve_table
      return nil if table.null?

      Proc(Nil).new(table.value.revert_working_copy, Pointer(Void).null).call

      matrix = LibChaperoneSetup::HmdMatrix34.new
      read = Proc(LibChaperoneSetup::HmdMatrix34*, Bool).new(
        table.value.get_working_standing_zero_pose_to_raw_tracking_pose, Pointer(Void).null,
      )
      unless read.call(pointerof(matrix))
        Log.warn { "基準位置を読めなかった" } unless @read_failed
        @read_failed = true
        return nil
      end
      @read_failed = false
      ZeroPose.new(matrix.m)
    end

    def write_zero_pose(pose : ZeroPose) : Bool
      table = resolve_table
      return false if table.null?

      matrix = LibChaperoneSetup::HmdMatrix34.new
      matrix.m = pose.m
      Proc(LibChaperoneSetup::HmdMatrix34*, Nil).new(
        table.value.set_working_standing_zero_pose_to_raw_tracking_pose, Pointer(Void).null,
      ).call(pointerof(matrix))

      committed =
        if @setup_standing_aware
          Proc(Int32, Bool, Bool).new(table.value.commit_working_copy, Pointer(Void).null)
            .call(LibChaperoneSetup::CONFIG_FILE_LIVE, false)
        else
          Proc(Int32, Bool).new(table.value.commit_working_copy, Pointer(Void).null)
            .call(LibChaperoneSetup::CONFIG_FILE_LIVE)
        end
      Log.warn { "基準位置を確定できなかった" } unless committed
      committed
    end

    # 関数テーブルは初期化の間だけ有効である。初期化の番号が変わっていたら取り直す。
    private def resolve_table : LibChaperoneSetup::FnTable*
      return Pointer(LibChaperoneSetup::FnTable).null unless @openvr.opened?
      # 取れなかった場合も、同じ初期化の間は取り直さない。
      # 取り直すと、呼ばれるたびに同じエラーを書くことになる。
      return @table if @table_session == @openvr.session

      @table = Pointer(LibChaperoneSetup::FnTable).null
      @table_session = @openvr.session
      VERSIONS.each do |version|
        table = @openvr.interface(version).as(LibChaperoneSetup::FnTable*)
        next if table.null?

        @table = table
        @setup_standing_aware = version == VERSIONS[0]
        Log.info { "#{version} を使う" }
        return @table
      end

      Log.error { "SteamVR が #{VERSIONS.join(" と ")} のどちらにも対応していないため、基準位置を読み書きできない" }
      @table
    end
  end
end
