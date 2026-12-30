require "json"
require "log"
require "./ffi"
require "./repository"

module SteamVR
  # openvr_api.dll を実行時に解決して呼ぶ Repository 実装。
  #
  # インターフェースバージョンは openvr_capi.h の記述に合わせて固定する。
  # openvr_api.dll は後方互換に保たれているため、このアプリが要求する版が古い分には問題にならないが、
  # 逆に SteamVR 側が古くて要求する版を持たない場合は FnTable の並びが合わない。
  # そのため起動時に VR_IsInterfaceVersionValid で検証し、通らなければ SteamVR 連携を無効にする。
  class OpenVRRepository < Repository
    Log = ::Log.for("steamvr")

    IVRSYSTEM_VERSION       = "IVRSystem_026"
    IVRAPPLICATIONS_VERSION = "IVRApplications_008"

    def initialize
      @library = Pointer(Void).null
      @shutdown_internal = nil.as(Proc(Nil)?)
      @system = Pointer(LibOpenVR::IVRSystemFnTable).null
      @applications = Pointer(LibOpenVR::IVRApplicationsFnTable).null
      @opened = false
      @reported_init_error = nil.as(Int32?)
      @logged_library_path = nil.as(String?)
      @get_generic = nil.as(Proc(UInt8*, Int32*, Void*)?)
      @version_valid = nil.as(Proc(UInt8*, Bool)?)
      @session = 0_i64
    end

    def opened? : Bool
      @opened
    end

    # 初期化に成功するたびに進む番号。
    #
    # interface で受け取った FnTable は、その初期化の間だけ有効である。
    # 受け取った側はこの番号を覚えておき、変わっていたら取り直す。
    getter session : Int64

    # ほかのコンテキストが同じ接続で別のインターフェースを使うための口。
    # FnTable を返す。初期化できていないときと、SteamVR がその版を持たないときは null を返す。
    #
    # OpenVR の初期化はプロセスに 1 つしか持てない。
    # IVROverlay や IVRChaperoneSetup を使うコンテキストは、自分で初期化せずにここから受け取る。
    def interface(version : String) : Void*
      get_generic = @get_generic
      version_valid = @version_valid
      return Pointer(Void).null unless @opened && get_generic && version_valid
      return Pointer(Void).null unless version_valid.call(version.to_unsafe)

      error = 0
      get_generic.call("FnTable:#{version}".to_unsafe, pointerof(error))
    end

    # openvr_api.dll の解決、OpenVR の初期化、FnTable の取得までを行う。
    # どこで失敗しても SteamVR 連携を無効にするだけで、本体の常駐は続けられる。
    #
    # 初期化には Background を渡す。
    # SteamVR が動いていなければ、この種別だけが SteamVR を起こさずに失敗する。
    # 常駐を手動で起動しただけで SteamVR まで起動するのを避けるために選んでいる。
    #
    # SteamVR を起動しないことは、初期化の成功ではなく失敗として表れる。
    # 呼び出し側はこの失敗を異常として扱わず、60 秒ごとに開き直す。
    def open : Bool
      return true if @opened

      unless load_library
        Log.debug { "openvr_api.dll を解決できなかった" }
        return false
      end

      init = resolve("VR_InitInternal2").try do |pointer|
        Proc(Int32*, Int32, UInt8*, UInt64).new(pointer, Pointer(Void).null)
      end
      shutdown = resolve("VR_ShutdownInternal").try do |pointer|
        Proc(Nil).new(pointer, Pointer(Void).null)
      end
      get_generic = resolve("VR_GetGenericInterface").try do |pointer|
        Proc(UInt8*, Int32*, Void*).new(pointer, Pointer(Void).null)
      end
      version_valid = resolve("VR_IsInterfaceVersionValid").try do |pointer|
        Proc(UInt8*, Bool).new(pointer, Pointer(Void).null)
      end

      unless init && shutdown && get_generic && version_valid
        Log.error { "openvr_api.dll から必要な関数を解決できなかった" }
        return unload
      end

      error = 0
      init.call(pointerof(error), LibOpenVR::APPLICATION_TYPE_BACKGROUND, Pointer(UInt8).null)
      unless error == LibOpenVR::ERROR_NONE
        report_init_failure(error)
        return unload
      end
      @reported_init_error = nil
      @shutdown_internal = shutdown

      unless version_valid.call(IVRSYSTEM_VERSION.to_unsafe) &&
             version_valid.call(IVRAPPLICATIONS_VERSION.to_unsafe)
        Log.error do
          "SteamVR が #{IVRSYSTEM_VERSION} と #{IVRAPPLICATIONS_VERSION} に対応していないため " \
          "SteamVR 連携を無効にする"
        end
        return close_and_unload
      end

      @system = get_generic
        .call("FnTable:#{IVRSYSTEM_VERSION}".to_unsafe, pointerof(error))
        .as(LibOpenVR::IVRSystemFnTable*)
      @applications = get_generic
        .call("FnTable:#{IVRAPPLICATIONS_VERSION}".to_unsafe, pointerof(error))
        .as(LibOpenVR::IVRApplicationsFnTable*)

      if @system.null? || @applications.null?
        Log.error { "OpenVR の FnTable を取得できなかった" }
        return close_and_unload
      end

      @get_generic = get_generic
      @version_valid = version_valid
      @session += 1
      @opened = true
      Log.info { "OpenVR を初期化した" }
      true
    end

    def close : Nil
      return unless @opened
      close_and_unload
    end

    def add_application_manifest(manifest_path : String) : Bool
      return false unless @opened
      call = Proc(UInt8*, Bool, Int32).new(@applications.value.add_application_manifest, Pointer(Void).null)
      check("AddApplicationManifest", call.call(manifest_path.to_unsafe, false))
    end

    def remove_application_manifest(manifest_path : String) : Bool
      return false unless @opened
      call = Proc(UInt8*, Int32).new(@applications.value.remove_application_manifest, Pointer(Void).null)
      check("RemoveApplicationManifest", call.call(manifest_path.to_unsafe))
    end

    def set_auto_launch(app_key : String, enabled : Bool) : Bool
      return false unless @opened
      call = Proc(UInt8*, Bool, Int32).new(@applications.value.set_application_auto_launch, Pointer(Void).null)
      check("SetApplicationAutoLaunch", call.call(app_key.to_unsafe, enabled))
    end

    def auto_launch?(app_key : String) : Bool
      return false unless @opened
      call = Proc(UInt8*, Bool).new(@applications.value.get_application_auto_launch, Pointer(Void).null)
      call.call(app_key.to_unsafe)
    end

    # 溜まっているイベントを読み切り、終了要求が含まれていたかを返す。
    def quit_requested? : Bool
      return false unless @opened

      call = Proc(LibOpenVR::PVREvent, UInt32, Bool).new(@system.value.poll_next_event, Pointer(Void).null)
      event = uninitialized LibOpenVR::VREvent
      requested = false
      while call.call(pointerof(event), sizeof(LibOpenVR::VREvent).to_u32)
        requested = true if event.event_type == LibOpenVR::EVENT_QUIT
      end
      requested
    end

    def acknowledge_quit : Nil
      return unless @opened
      Proc(Nil).new(@system.value.acknowledge_quit_exiting, Pointer(Void).null).call
    end

    # スタンディング空間での HMD の今の姿勢。初期化できていなければ nil を返す。
    #
    # 予測はしない（0 秒先）。描画に使う姿勢ではなく、今どこにあるかを知るために読む。
    def hmd_pose : DevicePose?
      return nil unless @opened

      call = Proc(Int32, Float32, LibOpenVR::TrackedDevicePose*, UInt32, Nil).new(
        @system.value.get_device_to_absolute_tracking_pose, Pointer(Void).null,
      )
      # HMD の番号は 0 なので、配列の先頭 1 つだけを受け取れば足りる。
      pose = LibOpenVR::TrackedDevicePose.new
      call.call(LibOpenVR::TRACKING_UNIVERSE_STANDING, 0_f32, pointerof(pose), 1_u32)

      DevicePose.new(
        pose.device_to_absolute_tracking.m,
        pose.tracking_result,
        pose.pose_is_valid != 0,
        pose.device_is_connected != 0,
      )
    end

    # 全機器の今の姿勢。添字が機器の番号である。
    # universe は姿勢を表す空間で、省くとスタンディング空間になる。
    # 初期化できていなければ空の配列を返す。
    def device_poses(universe : Int32 = LibOpenVR::TRACKING_UNIVERSE_STANDING) : Array(DevicePose)
      return [] of DevicePose unless @opened

      call = Proc(Int32, Float32, LibOpenVR::TrackedDevicePose*, UInt32, Nil).new(
        @system.value.get_device_to_absolute_tracking_pose, Pointer(Void).null,
      )
      poses = StaticArray(LibOpenVR::TrackedDevicePose, LibOpenVR::MAX_TRACKED_DEVICE_COUNT).new do
        LibOpenVR::TrackedDevicePose.new
      end
      call.call(universe, 0_f32, poses.to_unsafe, poses.size.to_u32)

      poses.to_a.map do |pose|
        DevicePose.new(
          pose.device_to_absolute_tracking.m,
          pose.tracking_result,
          pose.pose_is_valid != 0,
          pose.device_is_connected != 0,
        )
      end
    end

    # 機器のトラッキングシステムの名前（"lighthouse" など）。読めなければ空文字列を返す。
    def device_tracking_system(index : Int32) : String
      device_string(index, LibOpenVR::PROP_TRACKING_SYSTEM_NAME)
    end

    # 機器のシリアル番号。読めなければ空文字列を返す。
    def device_serial(index : Int32) : String
      device_string(index, LibOpenVR::PROP_SERIAL_NUMBER)
    end

    # その手のコントローラーで押されているボタン。ビットの位置が EVRButtonId である。
    # コントローラーが無いか、状態を読めなければ nil を返す。
    #
    # アクションを定義する新しい入力の仕組みではなく、機器の状態をそのまま読む。
    # 読むのは長押し 1 つで、コントローラーの種類ごとの割り当てを利用者に求めたくないためである。
    def controller_buttons(hand : Hand) : UInt64?
      index = controller_index(hand)
      return nil unless index

      call = Proc(UInt32, LibOpenVR::VRControllerState*, UInt32, Bool).new(
        @system.value.get_controller_state, Pointer(Void).null,
      )
      state = LibOpenVR::VRControllerState.new
      return nil unless call.call(index, pointerof(state), sizeof(LibOpenVR::VRControllerState).to_u32)
      state.button_pressed
    end

    # その手のコントローラーを 1 回だけ短く震わせる。microseconds は 1 回の長さで、上限は 3999 である。
    # 続けて震わせるには、数ミリ秒おきに呼び続ける。
    def haptic_pulse(hand : Hand, microseconds : Int32) : Nil
      index = controller_index(hand)
      return unless index

      call = Proc(UInt32, UInt32, UInt16, Nil).new(@system.value.trigger_haptic_pulse, Pointer(Void).null)
      call.call(index, 0_u32, microseconds.clamp(0, 3999).to_u16)
    end

    # スタンディング空間での、その手のコントローラーの今の姿勢。コントローラーが無ければ nil を返す。
    def controller_pose(hand : Hand) : DevicePose?
      index = controller_index(hand)
      return nil unless index
      device_poses[index]?
    end

    # その手のコントローラーの機器の番号。コントローラーが無ければ nil を返す。
    def controller_index(hand : Hand) : UInt32?
      return nil unless @opened

      role = hand.left? ? LibOpenVR::CONTROLLER_ROLE_LEFT_HAND : LibOpenVR::CONTROLLER_ROLE_RIGHT_HAND
      call = Proc(Int32, UInt32).new(
        @system.value.get_tracked_device_index_for_controller_role, Pointer(Void).null,
      )
      index = call.call(role)
      index == LibOpenVR::TRACKED_DEVICE_INDEX_INVALID ? nil : index
    end

    private def device_string(index : Int32, property : Int32) : String
      return "" unless @opened
      return "" unless (0...LibOpenVR::MAX_TRACKED_DEVICE_COUNT).includes?(index)

      call = Proc(UInt32, Int32, UInt8*, UInt32, Int32*, UInt32).new(
        @system.value.get_string_tracked_device_property, Pointer(Void).null,
      )
      buffer = Bytes.new(256)
      error = 0
      # 戻り値は終端の NUL を含む長さである。
      length = call.call(index.to_u32, property, buffer.to_unsafe, buffer.size.to_u32, pointerof(error))
      return "" unless error == LibOpenVR::ERROR_NONE && length > 1 && length <= buffer.size
      String.new(buffer[0, length - 1]).scrub
    end

    # openvrpaths.vrpath の runtime 配列から openvr_api.dll を探す。
    private def load_library : Bool
      return true unless @library.null?

      runtime_directories.each do |directory|
        path = File.join(directory, "bin", "win64", "openvr_api.dll")
        next unless File.exists?(path)

        handle = LibDynamicLoad.load_library_w(path.to_utf16.to_unsafe)
        next if handle.null?

        @library = handle
        report_library_loaded(path)
        return true
      end
      false
    end

    # OpenVR 標準のパス設定ファイルを一次の情報源とし、読めなければ既定のインストール先を試す。
    private def runtime_directories : Array(String)
      directories = [] of String

      if local_app_data = ENV["LOCALAPPDATA"]?
        vrpath = File.join(local_app_data, "openvr", "openvrpaths.vrpath")
        if File.exists?(vrpath)
          begin
            JSON.parse(File.read(vrpath))["runtime"].as_a.each do |entry|
              entry.as_s?.try { |directory| directories << directory }
            end
          rescue ex
            Log.warn(exception: ex) { "openvrpaths.vrpath を読めなかった: #{vrpath}" }
          end
        end
      end

      if program_files = ENV["ProgramFiles(x86)"]?
        directories << File.join(program_files, "Steam", "steamapps", "common", "SteamVR")
      end
      directories.uniq!
    end

    private def resolve(name : String) : Void*?
      pointer = LibDynamicLoad.get_proc_address(@library, name.to_unsafe)
      pointer.null? ? nil : pointer
    end

    # 解決できた場所を出す。ただし場所が変わったときだけ書く。
    #
    # SteamVR を起動していない間、open は毎回失敗し、その後始末で DLL を手放す。
    # Background で初期化するため、この経路は常に通る。
    # 次の再試行は読み込むところからやり直すため、そのたびに書くと
    # VR を使わない日のログがこの 1 行だけで埋まる。
    #
    # 手放すのをやめて読み込んだままにする手は採らない。
    # openvr_api.dll のファイルが掴まれ、常駐している間 SteamVR の更新や
    # 再インストールを妨げる。それが起きるのは SteamVR を止めている間、
    # つまりまさにこの経路を通っているときである。
    #
    # 場所が変わったら書き直す。移した先を黙られると、
    # 古い場所を見に行ったまま追えなくなる。
    private def report_library_loaded(path : String) : Nil
      if @logged_library_path == path
        Log.debug { "openvr_api.dll をロードした: #{path}" }
        return
      end

      @logged_library_path = path
      Log.info { "openvr_api.dll をロードした: #{path}" }
    end

    # 初期化の失敗を、SteamVR が動いていないだけの場合と切り分けて出す。
    #
    # Background で初期化するため、SteamVR を起動していない間はここを必ず通る。
    # 既定のログレベルは info であり、そちらへ上げると VR を使わない日のログが
    # 60 秒ごとの同じ 1 行で埋まる。異常ではないので debug に留める。
    #
    # それ以外の失敗は目に触れる必要がある。
    # ただし再試行のたびに繰り返されるため、番号が変わったときだけ書く。
    private def report_init_failure(error : Int32) : Nil
      if error == LibOpenVR::ERROR_NO_SERVER_FOR_BACKGROUND_APP
        Log.debug { "SteamVR が動いていないため OpenVR を初期化しなかった" }
        @reported_init_error = nil
        return
      end

      if @reported_init_error == error
        Log.debug { "OpenVR の初期化に失敗した (#{error})" }
        return
      end

      @reported_init_error = error
      Log.warn { "OpenVR の初期化に失敗した (#{error})" }
    end

    private def check(operation : String, error : Int32) : Bool
      return true if error == LibOpenVR::ERROR_NONE
      Log.error { "#{operation} が失敗した (#{error})" }
      false
    end

    private def close_and_unload : Bool
      @shutdown_internal.try(&.call)
      @shutdown_internal = nil
      @system = Pointer(LibOpenVR::IVRSystemFnTable).null
      @applications = Pointer(LibOpenVR::IVRApplicationsFnTable).null
      @get_generic = nil
      @version_valid = nil
      @opened = false
      unload
    end

    private def unload : Bool
      LibDynamicLoad.free_library(@library) unless @library.null?
      @library = Pointer(Void).null
      false
    end
  end
end
