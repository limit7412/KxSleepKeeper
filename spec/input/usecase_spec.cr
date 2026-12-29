require "../spec_helper"
require "../../src/input/usecase"

private class FakeControllers < Input::Repository
  property left : UInt64? = 0_u64
  property right : UInt64? = 0_u64
  getter pulses = [] of Input::Hand

  def buttons(hand : Input::Hand) : UInt64?
    hand.left? ? left : right
  end

  def pulse(hand : Input::Hand) : Nil
    @pulses << hand
  end

  property left_pose : StaticArray(Float32, 12)? = nil
  property right_pose : StaticArray(Float32, 12)? = nil
  property? dashboard_open : Bool = false

  def pose(hand : Input::Hand) : StaticArray(Float32, 12)?
    hand.left? ? left_pose : right_pose
  end
end

private TRIGGER = 1_u64 << 33

# 水平の向き heading（ラジアン）を指し、pitch（ラジアン）だけ上を向いたコントローラーの姿勢。
# 機器の前は -Z なので、3 列目へ前の逆を入れる。
private def pointing(heading : Float64, pitch : Float64 = 0.0) : StaticArray(Float32, 12)
  x = Math.sin(heading) * Math.cos(pitch)
  y = Math.sin(pitch)
  z = Math.cos(heading) * Math.cos(pitch)
  StaticArray[
    0_f32, 0_f32, (-x).to_f32, 0_f32,
    0_f32, 1_f32, (-y).to_f32, 1_f32,
    0_f32, 0_f32, (-z).to_f32, 0_f32,
  ]
end

private A = 1_u64 << 7

describe Input::LongPress do
  it "両手で押し続けた長さが設定に届いたら、1 回だけ知らせる" do
    controllers = FakeControllers.new
    long_press = Input::LongPress.new(controllers)
    start = Time.instant

    controllers.left = A
    controllers.right = A
    long_press.step(start).should be_false
    long_press.step(start + 1.9.seconds).should be_false
    long_press.step(start + 2.seconds).should be_true
    # 押したままでは繰り返さない。
    long_press.step(start + 5.seconds).should be_false

    # 離して押し直せば、また数え始める。
    controllers.right = 0_u64
    long_press.step(start + 6.seconds).should be_false
    controllers.right = A
    long_press.step(start + 7.seconds).should be_false
    long_press.step(start + 9.seconds).should be_true
  end

  it "片手だけでは成立しない" do
    controllers = FakeControllers.new
    long_press = Input::LongPress.new(controllers)
    start = Time.instant

    controllers.left = A
    long_press.step(start).should be_false
    long_press.step(start + 3.seconds).should be_false
  end

  it "途中で離したら数え直す" do
    controllers = FakeControllers.new
    long_press = Input::LongPress.new(controllers)
    start = Time.instant

    controllers.left = A
    controllers.right = A
    long_press.step(start)
    controllers.left = 0_u64
    long_press.step(start + 1.second)
    controllers.left = A
    long_press.step(start + 1.5.seconds).should be_false
    long_press.step(start + 2.5.seconds).should be_false
    long_press.step(start + 3.5.seconds).should be_true
  end

  it "ほかのボタンでは成立しない" do
    controllers = FakeControllers.new
    long_press = Input::LongPress.new(controllers)
    start = Time.instant

    controllers.left = 1_u64 << 2
    controllers.right = 1_u64 << 2
    long_press.step(start)
    long_press.step(start + 3.seconds).should be_false
  end

  it "見る手を片方やどちらかにできる" do
    controllers = FakeControllers.new
    long_press = Input::LongPress.new(controllers)
    long_press.settings = Input::Settings.new(hands: Input::Hands::Either, hold: 1.second)
    start = Time.instant

    controllers.right = A
    long_press.step(start)
    long_press.step(start + 1.second).should be_true
  end

  it "コントローラーを読めない間は成立しない" do
    controllers = FakeControllers.new
    long_press = Input::LongPress.new(controllers)
    start = Time.instant

    controllers.left = A
    controllers.right = nil
    long_press.step(start)
    long_press.step(start + 3.seconds).should be_false
  end

  it "無効にしていれば成立しない" do
    controllers = FakeControllers.new
    long_press = Input::LongPress.new(controllers)
    long_press.settings = Input::Settings.new(enabled: false)
    start = Time.instant

    controllers.left = A
    controllers.right = A
    long_press.step(start)
    long_press.step(start + 3.seconds).should be_false
  end
end

describe Input::Haptics do
  it "震わせる区間の間だけ、両手を鳴らす" do
    controllers = FakeControllers.new
    haptics = Input::Haptics.new(controllers)
    start = Time.instant

    haptics.play(Input::PATTERN_RELEASED, start)
    haptics.step(start + 10.milliseconds)
    controllers.pulses.should eq [Input::Hand::Left, Input::Hand::Right]

    # 1 回目と 2 回目のあいだは鳴らさない。
    haptics.step(start + 200.milliseconds)
    controllers.pulses.size.should eq 2

    haptics.step(start + 300.milliseconds)
    controllers.pulses.size.should eq 4

    haptics.step(start + 500.milliseconds)
    controllers.pulses.size.should eq 4
    haptics.playing?.should be_false
  end

  it "無効にしていれば鳴らさない" do
    controllers = FakeControllers.new
    haptics = Input::Haptics.new(controllers)
    haptics.enabled = false
    start = Time.instant

    haptics.play(Input::PATTERN_ANCHORED, start)
    haptics.step(start + 10.milliseconds)
    controllers.pulses.should be_empty
  end
end

describe Input::Steer do
  it "始めるまでは、トリガーを引いても向きを返さない" do
    controllers = FakeControllers.new
    controllers.right = TRIGGER
    controllers.right_pose = pointing(1.0)
    steer = Input::Steer.new(controllers)

    steer.active?.should be_false
    steer.step.should be_nil
  end

  it "トリガーを引いている間、その手のコントローラーが指す水平の向きを返す" do
    controllers = FakeControllers.new
    controllers.right_pose = pointing(Math::PI / 2, 0.3)
    steer = Input::Steer.new(controllers)
    start = Time.instant
    steer.start(start)

    steer.step(start).should be_nil
    steer.steering?.should be_false

    controllers.right = TRIGGER
    steer.step(start).not_nil!.should be_close(Math::PI / 2, 1e-6)
    steer.steering?.should be_true

    controllers.right = 0_u64
    steer.step(start).should be_nil
  end

  it "両手で引いたときは、先に引いた手を使い続ける" do
    controllers = FakeControllers.new
    controllers.left_pose = pointing(-1.0)
    controllers.right_pose = pointing(1.0)
    steer = Input::Steer.new(controllers)
    start = Time.instant
    steer.start(start)

    controllers.left = TRIGGER
    steer.step(start).not_nil!.should be_close(-1.0, 1e-6)
    controllers.right = TRIGGER
    steer.step(start).not_nil!.should be_close(-1.0, 1e-6)

    controllers.left = 0_u64
    steer.step(start).not_nil!.should be_close(1.0, 1e-6)
  end

  it "真上に近い向きを指している間は、向きを返さない" do
    controllers = FakeControllers.new
    controllers.right = TRIGGER
    controllers.right_pose = pointing(0.5, 1.4)
    steer = Input::Steer.new(controllers)
    steer.start

    steer.step.should be_nil
    steer.steering?.should be_true
  end

  it "コントローラーを追跡できていなければ、向きを返さない" do
    controllers = FakeControllers.new
    controllers.right = TRIGGER
    steer = Input::Steer.new(controllers)
    steer.start

    steer.step.should be_nil
  end

  it "ダッシュボードが開いている間は、トリガーを引いても向きを返さない" do
    controllers = FakeControllers.new
    controllers.right = TRIGGER
    controllers.right_pose = pointing(1.0)
    controllers.dashboard_open = true
    steer = Input::Steer.new(controllers)
    steer.start

    steer.step.should be_nil
    steer.steering?.should be_false
  end

  it "最後にトリガーを引いてから 2 分で期限が切れる" do
    controllers = FakeControllers.new
    controllers.right_pose = pointing(1.0)
    steer = Input::Steer.new(controllers)
    start = Time.instant
    steer.start(start)

    steer.expired?(start + 119.seconds).should be_false
    controllers.right = TRIGGER
    steer.step(start + 100.seconds)
    controllers.right = 0_u64
    steer.expired?(start + 130.seconds).should be_false
    steer.expired?(start + 220.seconds).should be_true

    steer.stop
    steer.active?.should be_false
    steer.expired?(start + 300.seconds).should be_false
  end

  it "長押しのボタンがトリガーのときは、グリップで向きを動かす" do
    Input::Steer.button_for(Input::Settings.new).should eq 33
    Input::Steer.button_for(Input::Settings.new(button: 33)).should eq 2
    # 長押しを切にしていれば、重ならない。
    Input::Steer.button_for(Input::Settings.new(enabled: false, button: 33)).should eq 33

    controllers = FakeControllers.new
    controllers.right_pose = pointing(1.0)
    steer = Input::Steer.new(controllers)
    steer.button = 2
    steer.start

    controllers.right = TRIGGER
    steer.step.should be_nil
    controllers.right = 1_u64 << 2
    steer.step.not_nil!.should be_close(1.0, 1e-6)
  end
end
