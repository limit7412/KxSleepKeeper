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
    driver.version = 2_u32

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
end
