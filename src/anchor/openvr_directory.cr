require "../steamvr/openvr_repository"
require "./repository"

module Anchor
  # OpenVR から機器の一覧を読む DeviceDirectory 実装。
  #
  # 機器の番号は、ドライバが姿勢を受け取るときの番号と同じである。
  # ここで読んだ番号をそのままドライバへ渡せる。
  class OpenVRDirectory < DeviceDirectory
    def initialize(@openvr : SteamVR::OpenVRRepository)
    end

    def available? : Bool
      @openvr.opened?
    end

    def devices : Array(Device)
      found = [] of Device
      @openvr.device_poses.each_with_index do |pose, index|
        next unless pose.connected?
        found << Device.new(index, @openvr.device_serial(index), @openvr.device_tracking_system(index), true)
      end
      found
    end
  end
end
