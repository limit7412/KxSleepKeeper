require "log"
require "ovr_overlaykit_cr"
require "../steamvr/openvr_repository"
require "./repository"

module Marker
  # OpenVR を呼ぶ Repository 実装。
  #
  # OpenVR の初期化は SteamVR 連携コンテキストが持つ 1 つを使う。
  # IVROverlay の関数テーブルの並びは、ダッシュボードのタブと同じライブラリの宣言を使う。
  class OpenVRRepository < Repository
    Log = ::Log.for("marker")

    alias LibOverlay = OvrOverlaykit::LibOpenVR

    IVROVERLAY_VERSION = "IVROverlay_028"
    OVERLAY_KEY        = "kairo.kxsleepkeeper.marker"
    OVERLAY_NAME       = "KxSleepKeeper Marker"

    # ETrackingUniverseOrigin_TrackingUniverseStanding
    UNIVERSE_STANDING = 1
    # ETrackingResult_Running_OK
    RUNNING_OK = 200
    HEAD_INDEX =   0
    # 光の線に使う板の数。片手につき 2 枚である。
    BEAM_SLOTS = 4

    def initialize(@openvr : SteamVR::OpenVRRepository)
      @table = Pointer(LibOverlay::IVROverlayFnTable).null
      # 関数テーブルと板を受け取ったときの初期化の番号。変わっていたら取り直す。
      @table_session = 0_i64
      @handle = LibOverlay::OVERLAY_HANDLE_INVALID
      # 今の板へ送ってある画像。同じ画像を送り直さないために、画素の置き場所で覚える。
      @uploaded = Pointer(UInt8).null
      # 光の線の板。左手の 2 枚、右手の 2 枚の順である。
      @beams = Array(UInt64).new(BEAM_SLOTS, LibOverlay::OVERLAY_HANDLE_INVALID)
      @beam_uploaded = Array(Bool).new(BEAM_SLOTS, false)
    end

    def body(hips : Array(Int32), feet : Array(Int32)) : Body
      poses = @openvr.device_poses
      Body.new(average(poses, [HEAD_INDEX]), average(poses, hips), average(poses, feet))
    end

    def show(pixels : Bytes, width : Int32, height : Int32, placement : Placement) : Bool
      return false unless pixels.size == width * height * 4
      handle = resolve_overlay
      return false unless handle
      table = @table

      # 画像は、板へまだ送っていないときだけ送る。
      # 置き直すたびに送ると、SteamVR が前の画像を受け取り終える前に次が届き、要求が失敗する。
      unless @uploaded == pixels.to_unsafe
        raw = Proc(UInt64, Void*, UInt32, UInt32, UInt32, Int32).new(table.value.set_overlay_raw, Pointer(Void).null)
        return false unless check("SetOverlayRaw", raw.call(handle, pixels.to_unsafe.as(Void*), width.to_u32, height.to_u32, 4_u32))
        @uploaded = pixels.to_unsafe
      end

      width_m = Proc(UInt64, Float32, Int32).new(table.value.set_overlay_width_in_meters, Pointer(Void).null)
      return false unless check("SetOverlayWidthInMeters", width_m.call(handle, placement.width_m))

      matrix = placement.matrix
      transform = Proc(UInt64, Int32, Float32*, Int32).new(table.value.set_overlay_transform_absolute, Pointer(Void).null)
      return false unless check("SetOverlayTransformAbsolute", transform.call(handle, UNIVERSE_STANDING, matrix.to_unsafe))

      check("ShowOverlay", Proc(UInt64, Int32).new(table.value.show_overlay, Pointer(Void).null).call(handle))
    end

    def fade(alpha : Float64) : Nil
      handle = current_overlay
      return unless handle
      call = Proc(UInt64, Float32, Int32).new(@table.value.set_overlay_alpha, Pointer(Void).null)
      call.call(handle, alpha.clamp(0.0, 1.0).to_f32)
    end

    def hide : Nil
      handle = current_overlay
      return unless handle
      Proc(UInt64, Int32).new(@table.value.hide_overlay, Pointer(Void).null).call(handle)
    end

    def show_beams(pixels : Bytes, width : Int32, height : Int32, length_m : Float64) : Nil
      return unless pixels.size == width * height * 4
      return unless resolve_overlay
      table = @table

      # 線 1 本を、直交する 2 枚の板で出す。板は厚みが無く、1 枚では手首をひねって縁が目へ向いたときに見えなくなる。
      # どちらの板も、板の上（線の先）を機器の前（-Z）へ向け、手元の端を機器の位置へ合わせる。
      # 板の表は、1 枚目が機器の上（+Y）、2 枚目が機器の右（+X）を向く。
      back = (-length_m / 2.0).to_f32
      matrices = {
        StaticArray[
          1_f32, 0_f32, 0_f32, 0_f32,
          0_f32, 0_f32, 1_f32, 0_f32,
          0_f32, -1_f32, 0_f32, back,
        ],
        StaticArray[
          0_f32, 0_f32, 1_f32, 0_f32,
          -1_f32, 0_f32, 0_f32, 0_f32,
          0_f32, -1_f32, 0_f32, back,
        ],
      }
      BEAM_SLOTS.times do |slot|
        hand = slot < 2 ? SteamVR::Hand::Left : SteamVR::Hand::Right
        matrix = matrices[slot % 2]
        handle = resolve_beam(slot)
        next unless handle
        index = @openvr.controller_index(hand)
        unless index
          Proc(UInt64, Int32).new(table.value.hide_overlay, Pointer(Void).null).call(handle)
          next
        end

        unless @beam_uploaded[slot]
          raw = Proc(UInt64, Void*, UInt32, UInt32, UInt32, Int32).new(table.value.set_overlay_raw, Pointer(Void).null)
          next unless check("SetOverlayRaw", raw.call(handle, pixels.to_unsafe.as(Void*), width.to_u32, height.to_u32, 4_u32))
          @beam_uploaded[slot] = true
        end
        width_m = Proc(UInt64, Float32, Int32).new(table.value.set_overlay_width_in_meters, Pointer(Void).null)
        next unless check("SetOverlayWidthInMeters", width_m.call(handle, (length_m * width / height).to_f32))
        transform = Proc(UInt64, UInt32, Float32*, Int32).new(
          table.value.set_overlay_transform_tracked_device_relative, Pointer(Void).null)
        next unless check("SetOverlayTransformTrackedDeviceRelative", transform.call(handle, index, matrix.to_unsafe))
        check("ShowOverlay", Proc(UInt64, Int32).new(table.value.show_overlay, Pointer(Void).null).call(handle))
      end
    end

    def hide_beams : Nil
      return unless current_overlay
      @beams.each do |handle|
        next if handle == LibOverlay::OVERLAY_HANDLE_INVALID
        Proc(UInt64, Int32).new(@table.value.hide_overlay, Pointer(Void).null).call(handle)
      end
    end

    # 光の線の板を返す。無ければ作る。関数テーブルは resolve_overlay で取ってあること。
    private def resolve_beam(slot : Int32) : UInt64?
      handle = @beams[slot]
      return handle unless handle == LibOverlay::OVERLAY_HANDLE_INVALID

      key = "#{OVERLAY_KEY}.beam#{slot}"
      create = Proc(UInt8*, UInt8*, UInt64*, Int32).new(@table.value.create_overlay, Pointer(Void).null)
      error = create.call(key.to_unsafe, "#{OVERLAY_NAME} Beam".to_unsafe, pointerof(handle))
      if error == LibOverlay::OVERLAY_ERROR_KEY_IN_USE
        find = Proc(UInt8*, UInt64*, Int32).new(@table.value.find_overlay, Pointer(Void).null)
        error = find.call(key.to_unsafe, pointerof(handle))
      end
      return nil unless check("CreateOverlay", error)

      @beams[slot] = handle
    end

    # 追跡できている機器の位置の平均。1 つも無ければ nil を返す。
    private def average(poses : Array(SteamVR::DevicePose), indices : Array(Int32)) : Point?
      x = y = z = 0.0
      count = 0
      indices.each do |index|
        pose = poses[index]?
        next unless pose && pose.valid? && pose.connected? && pose.tracking_result == RUNNING_OK
        matrix = pose.matrix
        x += matrix[3]
        y += matrix[7]
        z += matrix[11]
        count += 1
      end
      count == 0 ? nil : Point.new(x / count, y / count, z / count)
    end

    # いまの初期化で作った板。作っていなければ nil を返す。
    private def current_overlay : UInt64?
      return nil unless @openvr.opened? && @openvr.session == @table_session
      return nil if @table.null? || @handle == LibOverlay::OVERLAY_HANDLE_INVALID
      @handle
    end

    # 板を返す。無ければ作る。SteamVR につながっていなければ nil を返す。
    private def resolve_overlay : UInt64?
      return nil unless @openvr.opened?
      current_overlay.try { |handle| return handle }

      # SteamVR へつなぎ直した後は、前の関数テーブルも板も使えない。
      @table = @openvr.interface(IVROVERLAY_VERSION).as(LibOverlay::IVROverlayFnTable*)
      @table_session = @openvr.session
      @handle = LibOverlay::OVERLAY_HANDLE_INVALID
      @uploaded = Pointer(UInt8).null
      @beams = Array(UInt64).new(BEAM_SLOTS, LibOverlay::OVERLAY_HANDLE_INVALID)
      @beam_uploaded = Array(Bool).new(BEAM_SLOTS, false)
      if @table.null?
        Log.warn { "SteamVR が #{IVROVERLAY_VERSION} に対応していないため、矢印を出せない" }
        return nil
      end

      create = Proc(UInt8*, UInt8*, UInt64*, Int32).new(@table.value.create_overlay, Pointer(Void).null)
      handle = LibOverlay::OVERLAY_HANDLE_INVALID
      error = create.call(OVERLAY_KEY.to_unsafe, OVERLAY_NAME.to_unsafe, pointerof(handle))
      if error == LibOverlay::OVERLAY_ERROR_KEY_IN_USE
        # 前の起動が片付けずに終わると、同じ名前の板が残る。それを使う。
        find = Proc(UInt8*, UInt64*, Int32).new(@table.value.find_overlay, Pointer(Void).null)
        error = find.call(OVERLAY_KEY.to_unsafe, pointerof(handle))
      end
      return nil unless check("CreateOverlay", error)

      @handle = handle
    end

    private def check(operation : String, error : Int32) : Bool
      return true if error == LibOverlay::ERROR_NONE
      Log.warn { "#{operation} が失敗した (#{error})" }
      false
    end
  end
end
