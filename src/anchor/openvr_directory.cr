require "../steamvr/openvr_repository"
require "./repository"
require "./space"

module Anchor
  # OpenVR から機器の一覧を読む DeviceDirectory 実装。
  #
  # 機器の番号は、ドライバが姿勢を受け取るときの番号と同じである。
  # ここで読んだ番号をそのままドライバへ渡せる。
  class OpenVRDirectory < DeviceDirectory
    # ETrackingResult_Running_OK
    RUNNING_OK = 200
    HEAD_INDEX =   0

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

    def body(hips : Array(Int32), feet : Array(Int32)) : Body
      poses = @openvr.device_poses
      Body.new(average(poses, [HEAD_INDEX]), average(poses, hips), average(poses, feet))
    end

    # HMD の姿勢を 2 つの空間で読み、向きの違いを求める。
    # 2 回の読み取りのあいだに頭が動いた分は誤差になるが、続けて呼ぶので角度に表れるほどではない。
    def raw_yaw_offset : Float64?
      standing = @openvr.device_poses[HEAD_INDEX]?
      raw = @openvr.device_poses(SteamVR::LibOpenVR::TRACKING_UNIVERSE_RAW)[HEAD_INDEX]?
      return nil unless standing && raw && tracked?(standing) && tracked?(raw)
      Space.yaw_offset(standing.matrix, raw.matrix)
    end

    private def tracked?(pose : SteamVR::DevicePose) : Bool
      pose.valid? && pose.connected? && pose.tracking_result == RUNNING_OK
    end

    # 追跡できている機器の位置の平均。1 つも無ければ nil を返す。
    private def average(poses : Array(SteamVR::DevicePose), indices : Array(Int32)) : Point?
      x = y = z = 0.0
      count = 0
      indices.each do |index|
        pose = poses[index]?
        next unless pose && tracked?(pose)
        matrix = pose.matrix
        x += matrix[3]
        y += matrix[7]
        z += matrix[11]
        count += 1
      end
      count == 0 ? nil : Point.new(x / count, y / count, z / count)
    end
  end
end
