require "../steamvr/openvr_repository"
require "./repository"

module Input
  # OpenVR を呼ぶ Repository 実装。
  class OpenVRRepository < Repository
    # 1 回の振動の長さ（マイクロ秒）。OpenVR が受け付ける上限に近い値である。
    PULSE_MICROSECONDS = 3900

    def initialize(@openvr : SteamVR::OpenVRRepository)
    end

    def buttons(hand : Hand) : UInt64?
      @openvr.controller_buttons(hand)
    end

    def pulse(hand : Hand) : Nil
      @openvr.haptic_pulse(hand, PULSE_MICROSECONDS)
    end
  end
end
