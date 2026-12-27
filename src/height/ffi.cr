module Height
  # IVRChaperoneSetup の関数テーブル。
  #
  # openvr_capi.h から機械的に写したものである。
  # 並び順そのものが ABI であり、要素を 1 つでも増減させると呼び出し先がずれる。
  # この宣言を参照するのは同じコンテキストの openvr_repository.cr だけとする。
  lib LibChaperoneSetup
    # EChaperoneConfigFile_Live
    CONFIG_FILE_LIVE = 1

    # HmdMatrix34_t。float m[3][4] を行優先で並べた 12 要素である。
    struct HmdMatrix34
      m : Float32[12]
    end

    # VR_IVRChaperoneSetup_FnTable（IVRChaperoneSetup_007、要素数 21）
    #
    # IVRChaperoneSetup_006 は要素数 20 で、set_working_setup_standing_zero_pose_to_raw_tracking_pose を持たない。
    # そこより前の 13 要素は並びが同じなので、006 の関数テーブルもこの宣言で読める。
    # ただし読んでよいのはその 13 要素までである。後ろは 1 つずつずれる。
    #
    # 引数が違う関数もある。commit_working_copy と export_live_to_buffer は、
    # 007 で bool の引数が 1 つ増えた。
    struct FnTable
      commit_working_copy : Void*                                       # CommitWorkingCopy
      revert_working_copy : Void*                                       # RevertWorkingCopy
      get_working_play_area_size : Void*                                # GetWorkingPlayAreaSize
      get_working_play_area_rect : Void*                                # GetWorkingPlayAreaRect
      get_working_collision_bounds_info : Void*                         # GetWorkingCollisionBoundsInfo
      get_live_collision_bounds_info : Void*                            # GetLiveCollisionBoundsInfo
      get_working_seated_zero_pose_to_raw_tracking_pose : Void*         # GetWorkingSeatedZeroPoseToRawTrackingPose
      get_working_standing_zero_pose_to_raw_tracking_pose : Void*       # GetWorkingStandingZeroPoseToRawTrackingPose
      set_working_play_area_size : Void*                                # SetWorkingPlayAreaSize
      set_working_collision_bounds_info : Void*                         # SetWorkingCollisionBoundsInfo
      set_working_perimeter : Void*                                     # SetWorkingPerimeter
      set_working_seated_zero_pose_to_raw_tracking_pose : Void*         # SetWorkingSeatedZeroPoseToRawTrackingPose
      set_working_standing_zero_pose_to_raw_tracking_pose : Void*       # SetWorkingStandingZeroPoseToRawTrackingPose
      set_working_setup_standing_zero_pose_to_raw_tracking_pose : Void* # SetWorkingSetupStandingZeroPoseToRawTrackingPose
      reload_from_disk : Void*                                          # ReloadFromDisk
      get_live_seated_zero_pose_to_raw_tracking_pose : Void*            # GetLiveSeatedZeroPoseToRawTrackingPose
      export_live_to_buffer : Void*                                     # ExportLiveToBuffer
      import_from_buffer_to_working : Void*                             # ImportFromBufferToWorking
      show_working_set_preview : Void*                                  # ShowWorkingSetPreview
      hide_working_set_preview : Void*                                  # HideWorkingSetPreview
      room_setup_starting : Void*                                       # RoomSetupStarting
    end
  end
end
