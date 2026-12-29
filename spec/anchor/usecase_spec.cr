require "../spec_helper"
require "../../src/anchor/usecase"

# ドライバの代わり。要求を読み、ドライバと同じ形の応答を返す。
private class FakeDriver < Anchor::DriverLink
  property? present : Bool = true
  property version : UInt32 = Anchor::Protocol::VERSION
  property hooks : UInt32 = 1_u32
  # 固定の要求へ返す結果。
  property anchor_result : UInt32 = Anchor::Protocol::RESULT_OK
  property state : Anchor::DriverState = Anchor::DriverState::Idle
  # 機器の姿勢がドライバを通っているか。
  property? poses_flowing : Bool = true
  getter commands = [] of UInt32
  getter targets = [] of {Int32, UInt32}
  getter mode = 0_u32
  # 固定の要求が持っていた、基準にする向き。持っていなければ nil。
  getter reference : Float32? = nil

  def call(request : Bytes) : Bytes?
    return nil unless present?

    format = IO::ByteFormat::LittleEndian
    input = IO::Memory.new(request)
    input.read_bytes(UInt32, format)
    input.read_bytes(UInt32, format)
    command = input.read_bytes(UInt32, format)
    mode = input.read_bytes(UInt32, format)
    input.read_bytes(Int32, format)
    count = input.read_bytes(UInt32, format)
    @commands << command

    result = Anchor::Protocol::RESULT_OK
    if version != Anchor::Protocol::VERSION
      result = Anchor::Protocol::RESULT_UNSUPPORTED_VERSION
    elsif command == Anchor::Protocol::COMMAND_ANCHOR
      result = anchor_result
      if result == Anchor::Protocol::RESULT_OK
        @state = Anchor::DriverState::Anchored
        @mode = mode
        @targets = Array.new(count.to_i) { {input.read_bytes(Int32, format), input.read_bytes(UInt32, format)} }
        input.pos = 24 + Anchor::Protocol::MAX_TARGETS * 8
        flags = input.read_bytes(UInt32, format)
        value = input.read_bytes(Float32, format)
        @reference = flags & Anchor::Protocol::FLAG_HAS_REFERENCE != 0 ? value : nil
      end
    elsif command == Anchor::Protocol::COMMAND_RELEASE
      @state = Anchor::DriverState::Releasing if @state.anchored?
    end

    output = IO::Memory.new
    output.write_bytes(Anchor::Protocol::MAGIC, format)
    output.write_bytes(version, format)
    output.write_bytes(result, format)
    return output.to_slice unless version == Anchor::Protocol::VERSION

    output.write_bytes(@state.value.to_u32, format)
    output.write_bytes(@mode, format)
    output.write_bytes(hooks, format)
    output.write_bytes(0_u64, format)
    9.times { output.write_bytes(0_f32, format) }
    output.write_bytes(0, format)
    age = poses_flowing? ? 5_u32 : Anchor::Protocol::AGE_NEVER
    output.write_bytes(age, format)
    output.write_bytes(@targets.size.to_u32, format)
    Anchor::Protocol::MAX_TARGETS.times do |i|
      target = @targets[i]?
      output.write_bytes(target ? target[0] : 0, format)
      output.write_bytes(target ? target[1] : 0_u32, format)
      output.write_bytes(age, format)
    end
    output.to_slice
  end
end

private class FakeDirectory < Anchor::DeviceDirectory
  property? available : Bool = true
  property devices : Array(Anchor::Device)
  # 体の位置。既定は、頭の真下に腰がある、立った形である。
  property current : Anchor::Body = STANDING
  property raw_yaw_offset : Float64? = 0.0

  STANDING = Anchor::Body.new(
    Anchor::Point.new(0.0, 1.6, 0.0), Anchor::Point.new(0.0, 1.0, 0.05), Anchor::Point.new(0.0, 0.1, 0.05))
  # 頭から +Z の向きへ寝た形。
  LYING = Anchor::Body.new(
    Anchor::Point.new(0.0, 0.5, 0.0), Anchor::Point.new(0.0, 0.45, 0.7), Anchor::Point.new(0.0, 0.45, 1.6))

  def body(hips : Array(Int32), feet : Array(Int32)) : Anchor::Body
    Anchor::Body.new(current.head, hips.empty? ? nil : current.hips, feet.empty? ? nil : current.feet)
  end

  def initialize
    @devices = [
      Anchor::Device.new(0, "LHR-HMD", "lighthouse", true),
      Anchor::Device.new(1, "LHR-LEFT", "lighthouse", true),
      Anchor::Device.new(5, "Hips", "standable", true),
      Anchor::Device.new(6, "Foot Left", "standable", true),
      Anchor::Device.new(7, "Foot Right", "standable", true),
      Anchor::Device.new(8, "Knee Left", "standable", true),
      Anchor::Device.new(9, "Chest", "standable", true),
      Anchor::Device.new(10, "Elbow Left", "standable", true),
    ]
  end
end

private def build
  driver = FakeDriver.new
  directory = FakeDirectory.new
  usecase = Anchor::Usecase.new(driver, directory)
  events = [] of Anchor::Event
  usecase.on_event = ->(event : Anchor::Event) { events << event; nil }
  {usecase, driver, directory, events}
end

describe Anchor::Usecase do
  describe ".select_targets" do
    it "トラッキングシステムが一致する機器を、シリアル番号の部位の名前で振り分ける" do
      targets = Anchor::Usecase.select_targets(FakeDirectory.new.devices, "Standable")
      targets.should eq [
        Anchor::Target.new(5, Anchor::Role::Hips),
        Anchor::Target.new(6, Anchor::Role::Foot),
        Anchor::Target.new(7, Anchor::Role::Foot),
        Anchor::Target.new(8, Anchor::Role::Leg),
        Anchor::Target.new(9, Anchor::Role::Torso),
      ]
    end

    it "ほかのトラッキングシステムの機器と、切れている機器は選ばない" do
      devices = [
        Anchor::Device.new(3, "Hips", "lighthouse", true),
        Anchor::Device.new(4, "Hips", "standable", false),
      ]
      Anchor::Usecase.select_targets(devices, "standable").should be_empty
    end
  end

  it "固定すると、対象と方式をドライバへ送る" do
    usecase, driver, _, events = build
    usecase.settings = Anchor::Settings.new(mode: Anchor::Mode::Freeze)

    usecase.anchor.should eq Anchor::Outcome::Anchored
    usecase.anchored?.should be_true
    usecase.link.should eq Anchor::Link::Ready
    driver.mode.should eq 2_u32
    driver.targets.should eq [{5, 2_u32}, {6, 4_u32}, {7, 4_u32}, {8, 3_u32}, {9, 1_u32}]
    events.map(&.outcome).should eq [Anchor::Outcome::Anchored]
    events[0].targets.size.should eq 5
  end

  it "切り替えは、固定していなければ固定し、していれば解除する" do
    usecase, driver, _, events = build

    usecase.toggle.should eq Anchor::Outcome::Anchored
    usecase.toggle.should eq Anchor::Outcome::Released
    usecase.anchored?.should be_false
    driver.commands.should eq [Anchor::Protocol::COMMAND_ANCHOR, Anchor::Protocol::COMMAND_RELEASE]
    events.map(&.outcome).should eq [Anchor::Outcome::Anchored, Anchor::Outcome::Released]
  end

  it "ドライバが応答しなければ、その旨を結末にする" do
    usecase, driver, _, _ = build
    driver.present = false

    usecase.anchor.should eq Anchor::Outcome::DriverMissing
    usecase.link.should eq Anchor::Link::Missing
    usecase.anchored?.should be_false
  end

  it "ドライバの版が合わなければ、固定しない" do
    usecase, driver, _, _ = build
    driver.version = Anchor::Protocol::VERSION + 1

    usecase.anchor.should eq Anchor::Outcome::DriverIncompatible
    usecase.link.should eq Anchor::Link::Incompatible
  end

  it "腰のトラッカーが無ければ、ドライバを呼ばない" do
    usecase, driver, directory, _ = build
    directory.devices = directory.devices.reject { |device| device.serial == "Hips" }

    usecase.anchor.should eq Anchor::Outcome::NoTrackers
    driver.commands.should be_empty
  end

  it "設定で無効にしているか、SteamVR につながっていなければ、ドライバを呼ばない" do
    usecase, driver, directory, _ = build
    usecase.settings = Anchor::Settings.new(enabled: false)
    usecase.anchor.should eq Anchor::Outcome::Disabled

    usecase.settings = Anchor::Settings.new
    directory.available = false
    usecase.anchor.should eq Anchor::Outcome::NotConnected
    driver.commands.should be_empty
  end

  it "ドライバが姿勢を受け取れていない理由を結末へ写す" do
    usecase, driver, _, _ = build
    driver.anchor_result = Anchor::Protocol::RESULT_NO_HIPS
    usecase.anchor.should eq Anchor::Outcome::NoHips

    driver.anchor_result = Anchor::Protocol::RESULT_NO_HEAD
    usecase.anchor.should eq Anchor::Outcome::NoHead

    # 関数を 1 つも掴めていなければ、そちらが原因である。
    driver.hooks = 0_u32
    usecase.anchor.should eq Anchor::Outcome::HookMissing
  end

  it "固定していないときの解除は、ドライバを呼ばない" do
    usecase, driver, _, _ = build
    usecase.release.should eq Anchor::Outcome::NotAnchored
    driver.commands.should be_empty
  end

  it "1 秒ごとにドライバの状態を読む" do
    usecase, driver, _, _ = build
    start = Time.instant

    usecase.step(start)
    usecase.step(start + 500.milliseconds)
    usecase.step(start + 1100.milliseconds)
    driver.commands.should eq [Anchor::Protocol::COMMAND_STATUS, Anchor::Protocol::COMMAND_STATUS]
    usecase.link.should eq Anchor::Link::Ready
  end

  it "ドライバの側で固定が外れていたら、認識を合わせて知らせる" do
    usecase, driver, _, events = build
    start = Time.instant
    usecase.anchor

    driver.state = Anchor::DriverState::Idle
    usecase.step(start)
    usecase.anchored?.should be_false
    events.last.outcome.should eq Anchor::Outcome::Released
    events.last.reason.should eq Anchor::Reason::Driver
  end

  it "ドライバが固定を保っていたら、その状態を引き継ぐ" do
    usecase, driver, _, events = build
    driver.state = Anchor::DriverState::Anchored

    usecase.step(Time.instant)
    usecase.anchored?.should be_true
    events.should be_empty
    usecase.toggle.should eq Anchor::Outcome::Released
  end

  it "SteamVR につながっていない間は、ドライバを呼ばない" do
    usecase, driver, directory, _ = build
    directory.available = false

    usecase.step(Time.instant)
    driver.commands.should be_empty
    usecase.link.should eq Anchor::Link::Unknown
  end

  describe "睡眠モードとの連動" do
    it "睡眠モードに入ったら固定し、抜けたら解除する" do
      usecase, _, _, events = build
      asleep = false
      usecase.sleeping = -> { asleep }
      start = Time.instant

      usecase.step(start)
      usecase.anchored?.should be_false

      asleep = true
      usecase.step(start + 2.seconds)
      usecase.anchored?.should be_true
      events.last.reason.should eq Anchor::Reason::Sleep

      asleep = false
      usecase.step(start + 4.seconds)
      usecase.anchored?.should be_false
      events.map(&.outcome).should eq [Anchor::Outcome::Anchored, Anchor::Outcome::Released]
    end

    it "抜けたときの解除が届かなければ、届くまで試し直す" do
      usecase, driver, _, events = build
      asleep = true
      usecase.sleeping = -> { asleep }
      start = Time.instant

      usecase.step(start)
      usecase.anchored?.should be_true

      # ドライバは固定したまま、通信だけが通らない。
      driver.present = false
      asleep = false
      usecase.step(start + 2.seconds)
      driver.state.anchored?.should be_true

      # 間隔が空くまでは試し直さない。
      driver.present = true
      before = driver.commands.count(Anchor::Protocol::COMMAND_RELEASE)
      usecase.step(start + 3.seconds)
      driver.commands.count(Anchor::Protocol::COMMAND_RELEASE).should eq before
      driver.state.anchored?.should be_true

      usecase.step(start + 8.seconds)
      driver.state.anchored?.should be_false
      usecase.anchored?.should be_false
      events.last.outcome.should eq Anchor::Outcome::Released
      events.last.reason.should eq Anchor::Reason::Sleep
    end

    it "抜けた後に手で固定したら、解除の試し直しをやめる" do
      usecase, driver, _, _ = build
      asleep = true
      usecase.sleeping = -> { asleep }
      start = Time.instant
      usecase.step(start)

      driver.present = false
      asleep = false
      usecase.step(start + 2.seconds)

      driver.present = true
      usecase.anchor.should eq Anchor::Outcome::Anchored
      usecase.step(start + 10.seconds)
      driver.state.anchored?.should be_true
    end

    it "固定できなければ間隔を空けて試し直し、失敗は 1 回だけ知らせる" do
      usecase, driver, directory, events = build
      hips = directory.devices
      directory.devices = hips.reject { |device| device.serial == "Hips" }
      usecase.sleeping = -> { true }
      start = Time.instant

      usecase.step(start)
      usecase.step(start + 1.second)
      usecase.step(start + 6.seconds)
      events.map(&.outcome).should eq [Anchor::Outcome::NoTrackers]

      directory.devices = hips
      usecase.step(start + 12.seconds)
      usecase.anchored?.should be_true
      events.map(&.outcome).should eq [Anchor::Outcome::NoTrackers, Anchor::Outcome::Anchored]
      driver.targets.size.should eq 5
    end

    it "先に手で固定していたら、睡眠モードに入っても基準を取り直さない" do
      usecase, driver, _, _ = build
      asleep = false
      usecase.sleeping = -> { asleep }
      start = Time.instant
      usecase.step(start)
      usecase.anchor

      asleep = true
      usecase.step(start + 2.seconds)
      driver.commands.count(Anchor::Protocol::COMMAND_ANCHOR).should eq 1
    end

    it "睡眠中に手で解除したら、固定し直さない" do
      usecase, driver, _, _ = build
      usecase.sleeping = -> { true }
      start = Time.instant
      usecase.step(start)
      usecase.anchored?.should be_true

      usecase.release
      usecase.step(start + 10.seconds)
      usecase.anchored?.should be_false
      driver.commands.count(Anchor::Protocol::COMMAND_ANCHOR).should eq 1
    end

    it "連動を切っていれば、睡眠モードに入っても固定しない" do
      usecase, driver, _, _ = build
      usecase.settings = Anchor::Settings.new(follow_sleep: false)
      usecase.sleeping = -> { true }

      usecase.step(Time.instant)
      driver.commands.should_not contain(Anchor::Protocol::COMMAND_ANCHOR)
    end
  end

  it "終了のときに、固定していれば解く" do
    usecase, driver, _, events = build
    usecase.anchor
    usecase.shutdown

    driver.commands.last.should eq Anchor::Protocol::COMMAND_RELEASE
    events.last.reason.should eq Anchor::Reason::Shutdown
  end

  describe "横になったら自動で固定する" do
    auto = Anchor::Settings.new(auto_lie: true, direction: 0.5, lie_after: 10.seconds)

    it "横になって待つ長さが過ぎたら、固定方向を基準にして固定する" do
      usecase, driver, directory, events = build
      usecase.settings = auto
      start = Time.instant
      usecase.step(start)
      directory.current = FakeDirectory::LYING
      usecase.step(start + 1.second)
      usecase.step(start + 10.seconds)
      usecase.anchored?.should be_false

      usecase.step(start + 11.seconds + 100.milliseconds)
      usecase.anchored?.should be_true
      usecase.pose.should eq Anchor::Pose::Lying
      events.map { |event| {event.outcome, event.reason} }.should eq [{Anchor::Outcome::Anchored, Anchor::Reason::Posture}]
      driver.reference.not_nil!.should be_close(0.5_f32, 1e-6)
    end

    it "横になってから固定するまでの間に手で解除したら、起き上がって横になり直すまで固定しない" do
      usecase, _, directory, events = build
      usecase.settings = auto
      start = Time.instant
      usecase.anchor
      usecase.step(start)
      directory.current = FakeDirectory::LYING
      usecase.step(start + 1.second)
      usecase.release
      usecase.step(start + 3.seconds)
      usecase.step(start + 12.seconds)
      usecase.step(start + 30.seconds)
      usecase.anchored?.should be_false

      directory.current = FakeDirectory::STANDING
      usecase.step(start + 31.seconds)
      usecase.step(start + 42.seconds)
      directory.current = FakeDirectory::LYING
      usecase.step(start + 43.seconds)
      usecase.step(start + 54.seconds)
      usecase.anchored?.should be_true
      events.last.reason.should eq Anchor::Reason::Posture
    end

    it "固定方向へ、空間の向きの違いを足してドライバへ渡す" do
      usecase, driver, directory, _ = build
      usecase.settings = auto
      directory.raw_yaw_offset = 3.0
      directory.current = FakeDirectory::LYING
      start = Time.instant
      usecase.step(start)
      usecase.step(start + 11.seconds)

      # 0.5 + 3.0 は π を越えるので、-π から π へ畳む。
      driver.reference.not_nil!.should be_close((3.5 - 2.0 * Math::PI).to_f32, 1e-5)
    end

    it "空間の向きの違いを読めなければ、今の姿勢を基準にして固定する" do
      usecase, driver, directory, _ = build
      usecase.settings = auto
      directory.raw_yaw_offset = nil
      directory.current = FakeDirectory::LYING
      start = Time.instant
      usecase.step(start)
      usecase.step(start + 11.seconds)

      usecase.anchored?.should be_true
      driver.reference.should be_nil
    end

    it "固定方向を決めていなければ、今の姿勢を基準にして固定する" do
      usecase, driver, directory, _ = build
      usecase.settings = Anchor::Settings.new(auto_lie: true)
      directory.current = FakeDirectory::LYING
      start = Time.instant
      usecase.step(start)
      usecase.step(start + 31.seconds)

      usecase.anchored?.should be_true
      driver.reference.should be_nil
    end

    it "姿勢をそのまま保つ方式では、横になっても自動で固定しない" do
      usecase, driver, directory, _ = build
      usecase.settings = Anchor::Settings.new(mode: Anchor::Mode::Freeze, auto_lie: true, direction: 0.5)
      directory.current = FakeDirectory::LYING
      start = Time.instant
      usecase.step(start)
      usecase.step(start + 11.seconds)
      usecase.step(start + 30.seconds)

      usecase.anchored?.should be_false
      driver.commands.should_not contain(Anchor::Protocol::COMMAND_ANCHOR)
    end

    it "起き上がって待つ長さが過ぎたら、解除する" do
      usecase, driver, directory, events = build
      usecase.settings = auto
      directory.current = FakeDirectory::LYING
      start = Time.instant
      usecase.step(start)
      usecase.step(start + 11.seconds)
      usecase.anchored?.should be_true

      directory.current = FakeDirectory::STANDING
      usecase.step(start + 12.seconds)
      usecase.step(start + 20.seconds)
      usecase.anchored?.should be_true
      usecase.step(start + 23.seconds)
      usecase.anchored?.should be_false
      events.last.outcome.should eq Anchor::Outcome::Released
      events.last.reason.should eq Anchor::Reason::Posture
      driver.commands.should contain Anchor::Protocol::COMMAND_RELEASE
    end

    it "見始めた時点で起きていただけなら、手で固定したものを解除しない" do
      usecase, _, _, _ = build
      usecase.anchor
      usecase.settings = auto
      start = Time.instant
      usecase.step(start)
      usecase.step(start + 12.seconds)

      usecase.pose.should eq Anchor::Pose::Upright
      usecase.anchored?.should be_true
    end

    it "横になっている間に手で解除したら、起き上がるまで固定し直さない" do
      usecase, _, directory, _ = build
      usecase.settings = auto
      directory.current = FakeDirectory::LYING
      start = Time.instant
      usecase.step(start)
      usecase.step(start + 11.seconds)
      usecase.release

      usecase.step(start + 30.seconds)
      usecase.step(start + 60.seconds)
      usecase.anchored?.should be_false
    end

    it "先に手で固定していたら、固定し直さない" do
      usecase, _, directory, events = build
      usecase.settings = auto
      directory.current = FakeDirectory::LYING
      usecase.anchor
      start = Time.instant
      usecase.step(start)
      usecase.step(start + 11.seconds)

      events.size.should eq 1
    end

    it "固定に失敗したら試し直し、失敗は 1 回だけ知らせる" do
      usecase, driver, directory, events = build
      usecase.settings = auto
      directory.current = FakeDirectory::LYING
      driver.anchor_result = Anchor::Protocol::RESULT_NO_HIPS
      start = Time.instant
      usecase.step(start)
      usecase.step(start + 11.seconds)
      usecase.step(start + 17.seconds)
      events.map(&.outcome).should eq [Anchor::Outcome::NoHips]

      driver.anchor_result = Anchor::Protocol::RESULT_OK
      usecase.step(start + 23.seconds)
      usecase.anchored?.should be_true
      events.map(&.outcome).should eq [Anchor::Outcome::NoHips, Anchor::Outcome::Anchored]
    end

    it "腰の位置が読めない間は、姿勢を決めず、固定も解除もしない" do
      usecase, _, directory, _ = build
      usecase.settings = auto
      directory.current = FakeDirectory::LYING
      start = Time.instant
      usecase.step(start)
      usecase.step(start + 11.seconds)
      usecase.anchored?.should be_true

      directory.current = Anchor::Body.new(FakeDirectory::STANDING.head, nil, nil)
      usecase.step(start + 12.seconds)
      usecase.step(start + 30.seconds)
      usecase.anchored?.should be_true
    end

    it "切っている間は、横になっても固定しない" do
      usecase, _, directory, _ = build
      directory.current = FakeDirectory::LYING
      start = Time.instant
      usecase.step(start)
      usecase.step(start + 30.seconds)

      usecase.anchored?.should be_false
      usecase.pose.should eq Anchor::Pose::Unknown
    end
  end

  it "睡眠モードによる固定でも、固定方向を基準にする" do
    usecase, driver, _, _ = build
    usecase.settings = Anchor::Settings.new(direction: -1.0)
    asleep = true
    usecase.sleeping = -> { asleep }
    usecase.step

    usecase.anchored?.should be_true
    driver.reference.not_nil!.should be_close(-1.0_f32, 1e-6)
  end

  it "手で固定するときも、固定方向を基準にする" do
    usecase, driver, _, events = build
    usecase.settings = Anchor::Settings.new(direction: -1.0)
    usecase.anchor

    driver.reference.not_nil!.should be_close(-1.0_f32, 1e-6)
    events.last.saved.should be_true
  end

  it "固定している間に手で固定し直すと、固定方向へ基準を取り直す" do
    usecase, driver, _, _ = build
    usecase.anchor
    driver.reference.should be_nil

    usecase.settings = Anchor::Settings.new(direction: 0.5)
    usecase.anchor
    driver.reference.not_nil!.should be_close(0.5_f32, 1e-6)
  end

  it "固定方向を決めていなければ、手での固定は今の姿勢を基準にする" do
    usecase, driver, _, events = build
    usecase.anchor

    driver.reference.should be_nil
    events.last.saved.should be_false
  end

  it "姿勢をそのまま保つ方式では、手で固定しても固定方向を使わない" do
    usecase, driver, _, events = build
    usecase.settings = Anchor::Settings.new(mode: Anchor::Mode::Freeze, direction: -1.0)
    usecase.anchor

    driver.reference.should be_nil
    events.last.saved.should be_false
  end
end
