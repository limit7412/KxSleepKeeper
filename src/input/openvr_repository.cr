require "ovr_overlaykit_cr"
require "../steamvr/openvr_repository"
require "./repository"

module Input
  # OpenVR を呼ぶ Repository 実装。
  class OpenVRRepository < Repository
    alias LibOverlay = OvrOverlaykit::LibOpenVR

    IVROVERLAY_VERSION = "IVROverlay_028"

    # 1 回の振動の長さ（マイクロ秒）。OpenVR が受け付ける上限に近い値である。
    PULSE_MICROSECONDS = 3900

    # ETrackingResult_Running_OK
    RUNNING_OK = 200

    def initialize(@openvr : SteamVR::OpenVRRepository)
      @overlay = Pointer(LibOverlay::IVROverlayFnTable).null
      # 関数テーブルを受け取ったときの初期化の番号。変わっていたら取り直す。
      @overlay_session = 0_i64
    end

    def buttons(hand : Hand) : UInt64?
      @openvr.controller_buttons(hand)
    end

    def pulse(hand : Hand) : Nil
      @openvr.haptic_pulse(hand, PULSE_MICROSECONDS)
    end

    def pose(hand : Hand) : StaticArray(Float32, 12)?
      pose = @openvr.controller_pose(hand)
      return nil unless pose && pose.valid? && pose.connected? && pose.tracking_result == RUNNING_OK
      pose.matrix
    end

    # 読めなければ、開いていないものとして扱う。
    def dashboard_open? : Bool
      return false unless @openvr.opened?

      unless @openvr.session == @overlay_session && !@overlay.null?
        @overlay = @openvr.interface(IVROVERLAY_VERSION).as(LibOverlay::IVROverlayFnTable*)
        @overlay_session = @openvr.session
      end
      return false if @overlay.null?
      Proc(Bool).new(@overlay.value.is_dashboard_visible, Pointer(Void).null).call
    end
  end
end
