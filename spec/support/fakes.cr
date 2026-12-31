require "../../src/config/repository"
require "../../src/height/repository"
require "../../src/steamvr/repository"

# 外部境界のテスト用実装。
# spec はこれらを差し込むので、SteamVR も設定ファイルも要らない。
module Fakes
  # ファイルを持たない Config::Repository 実装。
  class ConfigRepository < Config::Repository
    property stored : String?
    property save_count : Int32 = 0
    # 更新時刻。外部からの編集を真似るために手で進める。
    property modified : Time? = Time.unix(0)
    # load が失敗する状況を真似る。
    property unreadable : Bool = false
    # save が失敗する状況を真似る。読み取り専用や容量不足にあたる。
    property unwritable : Bool = false

    def initialize(@stored : String? = nil)
    end

    def path : String
      "(memory)"
    end

    def exists? : Bool
      !@stored.nil?
    end

    def load : Config::Root
      raise JSON::ParseException.new("壊れている", 1, 1) if @unreadable
      root = Config::Root.from_json(@stored || "{}")
      if json = @edit_after_next_load
        @edit_after_next_load = nil
        edit_externally(json)
      end
      root
    end

    def save(root : Config::Root) : Nil
      raise File::Error.new("書けない", file: path) if @unwritable
      @stored = root.to_json
      @save_count += 1
      # 書き出せば更新時刻も進む。
      @modified = @modified.try(&.+(1.second))
    end

    # 外部エディタでの編集を真似る。中身と更新時刻の両方を変える。
    def edit_externally(json : String) : Nil
      @stored = json
      @modified = @modified.try(&.+(1.second))
    end

    # 読み込みが終わった直後に外部から編集される状況を真似る。
    # 読んだ内容と更新時刻が食い違う隙間の確認に使う。
    property edit_after_next_load : String? = nil

    # 更新時刻を読んだ直後に外部から編集される状況を真似る。
    # 読み取りと書き出しの隙間を突く編集の確認に使う。
    property edit_after_next_check : String? = nil

    def modified_at : Time?
      current = @modified
      if json = @edit_after_next_check
        @edit_after_next_check = nil
        edit_externally(json)
      end
      current
    end
  end

  class SteamVRRepository < SteamVR::Repository
    property opened : Bool = true
    property auto_launch : Bool = false
    property quit : Bool = false
    property added_manifests : Array(String) = [] of String
    property removed_manifests : Array(String) = [] of String
    property acknowledged : Bool = false
    property fail_add : Bool = false
    property fail_remove : Bool = false
    property fail_set_auto_launch : Bool = false

    def open : Bool
      @opened = true
    end

    def close : Nil
      @opened = false
    end

    def opened? : Bool
      @opened
    end

    def add_application_manifest(manifest_path : String) : Bool
      return false if @fail_add
      @added_manifests << manifest_path
      true
    end

    def remove_application_manifest(manifest_path : String) : Bool
      return false if @fail_remove
      @removed_manifests << manifest_path
      true
    end

    def set_auto_launch(app_key : String, enabled : Bool) : Bool
      return false if @fail_set_auto_launch
      @auto_launch = enabled
      true
    end

    def auto_launch?(app_key : String) : Bool
      @auto_launch
    end

    def quit_requested? : Bool
      @quit
    end

    def acknowledge_quit : Nil
      @acknowledged = true
    end
  end

  # SteamVR を持たない Height::Repository 実装。
  #
  # 基準位置を書くと、実物と同じように HMD の見える高さも動く。
  # 書き直した後の確認まで含めて確かめるためである。
  class HeightRepository < Height::Repository
    property available : Bool = true
    property session : Int64 = 1_i64
    # HMD の実際の高さ。頭が動いたことを真似るときに変える。
    property head : Height::Position = Height::Position.new(0.0, 1.0, 0.0)
    property tracking_result : Int32 = Height::HmdSample::RUNNING_OK
    property pose_valid : Bool = true
    property connected : Bool = true
    # スタンディング空間の原点の高さ。プレイスペースがずれたことを真似るときに変える。
    property floor : Float64 = 0.0
    # スタンディング空間の原点の横の位置。プレイスペースが横へずれたことを真似るときに変える。
    property side : Float64 = 0.0
    # zero_pose が返す値。nil なら floor と side から作る。異常な値を真似るときに入れる。
    property zero_pose_override : Height::ZeroPose? = nil
    property unreadable : Bool = false
    property fail_write : Bool = false
    # 書いても基準位置が変わらない状況を真似る。ほかのアプリが書き戻す場合にあたる。
    property ignore_write : Bool = false
    # 確定できたと返すのに基準位置が変わらない書き込みの残り回数。SteamVR が確定を取りこぼす場合にあたる。
    property drop_writes : Int32 = 0
    property writes : Array(Height::ZeroPose) = [] of Height::ZeroPose

    def available? : Bool
      @available
    end

    def hmd_sample : Height::HmdSample?
      position = Height::Position.new(@head.x - @side, @head.y - @floor, @head.z)
      Height::HmdSample.new(position, @tracking_result, @pose_valid, @connected)
    end

    def zero_pose : Height::ZeroPose?
      return nil if @unreadable
      @zero_pose_override || begin
        m = Height::ZeroPose.identity.raised(@floor).m
        m[3] = @side.to_f32
        Height::ZeroPose.new(m)
      end
    end

    def write_zero_pose(pose : Height::ZeroPose) : Bool
      return false if @fail_write
      @writes << pose
      if @drop_writes > 0
        @drop_writes -= 1
      elsif !@ignore_write
        @floor = pose.translation.y
        @side = pose.translation.x
      end
      true
    end

    # トラッキングを失った状態にする。
    def lose : Nil
      @tracking_result = 201
    end

    def regain : Nil
      @tracking_result = Height::HmdSample::RUNNING_OK
    end
  end

  class ManifestStore < SteamVR::ManifestStore
    property files : Hash(String, String) = {} of String => String
    # 真にすると delete が例外を上げる。ファイルがロックされている状況を作る。
    property fail_delete : Bool = false

    def write(path : String, content : String) : Nil
      @files[path] = content
    end

    def delete(path : String) : Nil
      raise File::Error.new("消せなかった", file: path) if @fail_delete
      @files.delete(path)
    end

    def exists?(path : String) : Bool
      @files.has_key?(path)
    end
  end
end
