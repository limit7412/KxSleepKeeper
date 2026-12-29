require "../spec_helper"
require "file_utils"
require "log/spec"
require "../../src/driver/usecase"

# 登録を配列で持つだけの Registry。
private class FakeRegistry < Driver::Registry
  property available : Bool = true
  property drivers : Array(String) = [] of String
  # 登録と解除が失敗する状況を真似る。
  property fail_add : Bool = false
  property fail_remove : Bool = false
  # この文字列を含むフォルダの登録だけが失敗する状況を真似る。
  property fail_add_matching : String? = nil

  def available? : Bool
    @available
  end

  def add(path : String) : Bool
    return false if @fail_add
    return false if @fail_add_matching.try { |part| path.includes?(part) }
    @drivers << path
    true
  end

  def remove(path : String) : Bool
    return false if @fail_remove
    @drivers.reject! { |candidate| candidate == path }
    true
  end
end

private class FakeBundle < Driver::Bundle
  property files : Array(Driver::BundledFile)?

  def initialize(@files)
  end
end

private def bundled(dll : String = "dll") : Array(Driver::BundledFile)
  [
    Driver::BundledFile.new("kxsleepkeeper/bin/win64/driver_kxsleepkeeper.dll", dll.to_slice),
    Driver::BundledFile.new("kxsleepkeeper/driver.vrdrivermanifest", "{}".to_slice),
    Driver::BundledFile.new("OPENVR-LICENSE.txt", "license".to_slice),
  ]
end

private def with_root(&)
  root = File.join(Dir.tempdir, "kxsk-driver-#{Random::Secure.hex(6)}")
  begin
    yield root
  ensure
    FileUtils.rm_rf(root)
  end
end

private def usecase(root : String, registry : FakeRegistry, version = "1.2.3", files = bundled) : Driver::Usecase
  Driver::Usecase.new(FakeBundle.new(files), registry, root, version)
end

describe Driver::Usecase do
  it "導入すると、版ごとのフォルダへ書き出して登録する" do
    with_root do |root|
      registry = FakeRegistry.new
      driver = usecase(root, registry)

      driver.install(loaded: false).should eq Driver::Outcome::Installed

      target = File.join(root, "1.2.3", "kxsleepkeeper")
      registry.drivers.should eq [target]
      File.read(File.join(target, "bin", "win64", "driver_kxsleepkeeper.dll")).should eq "dll"
      File.exists?(File.join(target, "driver.vrdrivermanifest")).should be_true
      File.exists?(File.join(root, "1.2.3", "OPENVR-LICENSE.txt")).should be_true

      status = driver.status
      status.registration.should eq Driver::Registration::Current
      status.path.should eq target
      status.restart_pending.should be_false
    end
  end

  it "SteamVR が動いている間に導入すると、再起動待ちになる" do
    with_root do |root|
      driver = usecase(root, FakeRegistry.new)
      driver.install(loaded: true)
      driver.status.restart_pending.should be_true
    end
  end

  it "登録が無ければ、未導入として読む" do
    with_root do |root|
      registry = FakeRegistry.new
      # ほかのアプリのドライバは数えない。
      registry.drivers = ["C:\\Tools\\other\\driver"]
      status = usecase(root, registry).status
      status.registration.should eq Driver::Registration::None
      status.path.should be_nil
    end
  end

  it "ドライバを持たない本体では導入しない" do
    with_root do |root|
      registry = FakeRegistry.new
      driver = usecase(root, registry, files: nil)
      driver.status.bundled.should be_false
      driver.install(loaded: false).should eq Driver::Outcome::NotBundled
      registry.drivers.should be_empty
    end
  end

  it "SteamVR が見つからなければ、書き出さずに終える" do
    with_root do |root|
      registry = FakeRegistry.new
      registry.available = false
      usecase(root, registry).install(loaded: false).should eq Driver::Outcome::SteamVRNotFound
      Dir.exists?(root).should be_false
    end
  end

  it "登録に失敗したら、失敗として返す" do
    with_root do |root|
      registry = FakeRegistry.new
      registry.fail_add = true
      driver = usecase(root, registry)
      driver.install(loaded: true).should eq Driver::Outcome::RegisterFailed
      driver.status.restart_pending.should be_false
    end
  end

  it "同じ版の導入をやり直しても、登録は 1 つのままである" do
    with_root do |root|
      registry = FakeRegistry.new
      driver = usecase(root, registry)
      driver.install(loaded: false)
      driver.install(loaded: false).should eq Driver::Outcome::Installed
      registry.drivers.size.should eq 1
    end
  end

  it "大文字と小文字、区切りが違っても、同じフォルダとして読む" do
    with_root do |root|
      registry = FakeRegistry.new
      driver = usecase(root, registry)
      driver.install(loaded: false)
      registry.drivers = [File.join(root, "1.2.3", "kxsleepkeeper").upcase.gsub('/', '\\')]
      # 書き出したフォルダの有無は、登録にある綴りのまま確かめる。大文字と小文字を区別するファイルシステムでは欠けて見える。
      driver.status.registration.none?.should be_false
      driver.install(loaded: false).should eq Driver::Outcome::Installed
      registry.drivers.size.should eq 1
    end
  end

  describe "更新" do
    it "別の版を登録してあれば、起動のときに付け替える" do
      with_root do |root|
        registry = FakeRegistry.new
        usecase(root, registry, version: "1.0.0").install(loaded: false)

        driver = usecase(root, registry, version: "1.1.0", files: bundled("new"))
        driver.status.registration.should eq Driver::Registration::Stale
        driver.refresh(loaded: true).should eq Driver::Outcome::Installed

        target = File.join(root, "1.1.0", "kxsleepkeeper")
        registry.drivers.should eq [target]
        File.read(File.join(target, "bin", "win64", "driver_kxsleepkeeper.dll")).should eq "new"
        driver.status.registration.should eq Driver::Registration::Current
        driver.status.restart_pending.should be_true
      end
    end

    it "付け替えたあと、使わなくなった版のフォルダを消す" do
      with_root do |root|
        registry = FakeRegistry.new
        usecase(root, registry, version: "1.0.0").install(loaded: false)
        driver = usecase(root, registry, version: "1.1.0")
        driver.refresh(loaded: false)
        driver.clean

        Dir.exists?(File.join(root, "1.0.0")).should be_false
        Dir.exists?(File.join(root, "1.1.0")).should be_true
      end
    end

    it "同じ版を登録してあれば、何もしない" do
      with_root do |root|
        registry = FakeRegistry.new
        driver = usecase(root, registry)
        driver.install(loaded: false)
        driver.refresh(loaded: true).should be_nil
        driver.status.restart_pending.should be_false
      end
    end

    it "登録が無ければ、勝手に入れない" do
      with_root do |root|
        registry = FakeRegistry.new
        usecase(root, registry).refresh(loaded: false).should be_nil
        registry.drivers.should be_empty
      end
    end

    it "手で登録したものは、起動のときには付け替えない" do
      with_root do |root|
        registry = FakeRegistry.new
        registry.drivers = ["C:\\Tools\\KxSleepKeeper\\driver\\kxsleepkeeper"]
        driver = usecase(root, registry)
        driver.status.registration.should eq Driver::Registration::External
        driver.refresh(loaded: false).should be_nil
        registry.drivers.should eq ["C:\\Tools\\KxSleepKeeper\\driver\\kxsleepkeeper"]
      end
    end

    it "手で登録したものがあるときに導入すると、その登録を外して付け替える" do
      with_root do |root|
        registry = FakeRegistry.new
        registry.drivers = ["C:\\Tools\\KxSleepKeeper\\driver\\kxsleepkeeper", "C:\\Tools\\other\\driver"]
        driver = usecase(root, registry)
        driver.install(loaded: false).should eq Driver::Outcome::Installed
        registry.drivers.should eq ["C:\\Tools\\other\\driver", File.join(root, "1.2.3", "kxsleepkeeper")]
      end
    end

    it "古い登録を外せなければ、新しいものを足さない" do
      with_root do |root|
        registry = FakeRegistry.new
        registry.drivers = ["C:\\Tools\\KxSleepKeeper\\driver\\kxsleepkeeper"]
        registry.fail_remove = true
        usecase(root, registry).install(loaded: false).should eq Driver::Outcome::RegisterFailed
        registry.drivers.should eq ["C:\\Tools\\KxSleepKeeper\\driver\\kxsleepkeeper"]
      end
    end

    it "新しい版を登録できなければ、外した登録を戻す" do
      with_root do |root|
        registry = FakeRegistry.new
        usecase(root, registry, version: "1.0.0").install(loaded: false)
        old = File.join(root, "1.0.0", "kxsleepkeeper")

        # 新しい版の登録だけが失敗する。前の登録を戻す分は通す。
        registry.fail_add_matching = "1.1.0"
        driver = usecase(root, registry, version: "1.1.0")
        driver.refresh(loaded: true).should eq Driver::Outcome::RegisterFailed

        registry.drivers.should eq [old]
        driver.status.restart_pending.should be_false
      end
    end

    it "登録してあるフォルダのファイルが欠けていれば、入れ直す対象として読む" do
      with_root do |root|
        registry = FakeRegistry.new
        driver = usecase(root, registry)
        driver.install(loaded: false)
        File.delete(File.join(root, "1.2.3", "kxsleepkeeper", "driver.vrdrivermanifest"))

        driver.status.registration.should eq Driver::Registration::Stale
        driver.refresh(loaded: false).should eq Driver::Outcome::Installed
        driver.status.registration.should eq Driver::Registration::Current
      end
    end
  end

  describe "取り外し" do
    it "登録を外し、書き出したファイルを消す" do
      with_root do |root|
        registry = FakeRegistry.new
        registry.drivers = ["C:\\Tools\\other\\driver"]
        driver = usecase(root, registry)
        driver.install(loaded: false)

        driver.remove(loaded: true).should eq Driver::Outcome::Removed
        registry.drivers.should eq ["C:\\Tools\\other\\driver"]
        Dir.exists?(File.join(root, "1.2.3")).should be_false
        status = driver.status
        status.registration.should eq Driver::Registration::None
        status.restart_pending.should be_true
      end
    end

    it "登録が無ければ、何もせずにそう返す" do
      with_root do |root|
        usecase(root, FakeRegistry.new).remove(loaded: false).should eq Driver::Outcome::NotRegistered
      end
    end

    it "外せなければ、失敗として返し、ファイルも残す" do
      with_root do |root|
        registry = FakeRegistry.new
        driver = usecase(root, registry)
        driver.install(loaded: false)
        registry.fail_remove = true

        driver.remove(loaded: false).should eq Driver::Outcome::RegisterFailed
        Dir.exists?(File.join(root, "1.2.3", "kxsleepkeeper")).should be_true
      end
    end
  end

  describe "片付け" do
    it "消せなかったフォルダを、消したと記録しない" do
      with_root do |root|
        registry = FakeRegistry.new
        usecase(root, registry, version: "1.0.0").install(loaded: false)
        # SteamVR が DLL を読み込んでいて、消せない状況を真似る。
        locked = ->(path : String) { raise File::AccessDeniedError.new("Access denied", file: path) }
        driver = Driver::Usecase.new(FakeBundle.new(bundled), registry, root, "1.1.0", locked)
        driver.refresh(loaded: true)

        Log.capture("driver") do |logs|
          driver.clean
          logs.check(:info, /消せなかった.*1\.0\.0/)
          logs.empty
        end
        Dir.exists?(File.join(root, "1.0.0")).should be_true
      end
    end

    it "消せなかったフォルダを、次の機会に消す" do
      with_root do |root|
        registry = FakeRegistry.new
        usecase(root, registry, version: "1.0.0").install(loaded: false)
        locked = ->(path : String) { raise File::AccessDeniedError.new("Access denied", file: path) }
        Driver::Usecase.new(FakeBundle.new(bundled), registry, root, "1.1.0", locked).tap do |driver|
          driver.refresh(loaded: true)
          driver.clean
        end

        # 次の起動では、SteamVR は新しい版を読み込んでいて、前の版は消せる。
        driver = usecase(root, registry, version: "1.1.0")
        driver.refresh(loaded: true).should be_nil
        Log.capture("driver") do |logs|
          driver.clean
          logs.check(:info, /消した.*1\.0\.0/)
        end
        Dir.exists?(File.join(root, "1.0.0")).should be_false
        Dir.exists?(File.join(root, "1.1.0", "kxsleepkeeper")).should be_true
      end
    end

    it "投げずに戻っても、フォルダが残っていれば消したと記録しない" do
      with_root do |root|
        registry = FakeRegistry.new
        usecase(root, registry, version: "1.0.0").install(loaded: false)
        driver = Driver::Usecase.new(FakeBundle.new(bundled), registry, root, "1.1.0", ->(_path : String) { })
        driver.refresh(loaded: true)

        Log.capture("driver") do |logs|
          driver.clean
          logs.check(:info, /消せなかった.*1\.0\.0/)
          logs.empty
        end
      end
    end
  end

  it "登録を読めない間は、フォルダを消さない" do
    with_root do |root|
      registry = FakeRegistry.new
      driver = usecase(root, registry)
      driver.install(loaded: false)
      # 設定ファイルを読めないと、登録は空に見える。
      registry.available = false
      registry.drivers = [] of String

      driver.clean
      Dir.exists?(File.join(root, "1.2.3", "kxsleepkeeper")).should be_true
    end
  end
end
