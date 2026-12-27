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
