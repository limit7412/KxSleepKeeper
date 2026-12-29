require "../spec_helper"
require "../../src/anchor/posture"
require "../../src/anchor/space"

private def body(head, hips, feet = nil) : Anchor::Body
  point = ->(v : {Float64, Float64, Float64}?) { v.try { |p| Anchor::Point.new(*p) } }
  Anchor::Body.new(point.call(head), point.call(hips), point.call(feet))
end

private STANDING = body({0.0, 1.6, 0.0}, {0.0, 1.0, 0.05})
private SITTING  = body({0.0, 1.1, 0.0}, {0.0, 0.5, 0.15})
private LYING    = body({0.0, 0.5, 0.0}, {0.0, 0.45, 0.7}, {0.0, 0.45, 1.6})
# 上体を斜めに起こした形。傾きは 50 度ほどで、どちらとも決めない範囲にある。
private RECLINED = body({0.0, 0.9, 0.0}, {0.0, 0.5, 0.48})

describe Anchor::Posture do
  describe ".classify" do
    it "腰が頭の真下にあれば起きている、横にあれば寝ていると見る" do
      Anchor::Posture.classify(STANDING).should eq Anchor::Pose::Upright
      Anchor::Posture.classify(SITTING).should eq Anchor::Pose::Upright
      Anchor::Posture.classify(LYING).should eq Anchor::Pose::Lying
    end

    # 寝た姿勢の傾きは、記録では 77 度から 81 度だった。枕などで上体が上がった形も、寝ていると見る。
    it "傾きが 55 度を越えれば寝ていると見る" do
      propped = body({0.0, 0.9, 0.0}, {0.0, 0.5, 0.62})
      Anchor::Posture.classify(propped).should eq Anchor::Pose::Lying
    end

    it "高さには依らない" do
      lifted = body({0.0, 3.5, 0.0}, {0.0, 3.45, 0.7})
      Anchor::Posture.classify(lifted).should eq Anchor::Pose::Lying
    end

    it "あいだの傾きでは、前の判定を保つ" do
      Anchor::Posture.classify(RECLINED, Anchor::Pose::Lying).should eq Anchor::Pose::Lying
      Anchor::Posture.classify(RECLINED, Anchor::Pose::Upright).should eq Anchor::Pose::Upright
      Anchor::Posture.classify(RECLINED).should eq Anchor::Pose::Upright
    end

    it "頭か腰が読めなければ決めない" do
      Anchor::Posture.classify(body({0.0, 1.6, 0.0}, nil)).should eq Anchor::Pose::Unknown
      Anchor::Posture.classify(body(nil, {0.0, 1.0, 0.0})).should eq Anchor::Pose::Unknown
      Anchor::Posture.classify(body({Float64::NAN, 1.6, 0.0}, {0.0, 1.0, 0.0})).should eq Anchor::Pose::Unknown
    end
  end

  describe "#step" do
    it "横になった形が待つ長さだけ続いたら、寝たと確定する" do
      posture = Anchor::Posture.new
      start = Time.instant
      posture.step(LYING, 10.seconds, start).should be_nil
      posture.step(LYING, 10.seconds, start + 9.seconds).should be_nil
      posture.step(LYING, 10.seconds, start + 10.seconds).should eq Anchor::Pose::Lying
      posture.step(LYING, 10.seconds, start + 11.seconds).should be_nil
      posture.pose.should eq Anchor::Pose::Lying
    end

    it "寝たと確定した後にトラッキングが途切れ、あいだの傾きで戻っても、起きたと見ない" do
      posture = Anchor::Posture.new
      start = Time.instant
      posture.step(LYING, 10.seconds, start)
      posture.step(LYING, 10.seconds, start + 10.seconds).should eq Anchor::Pose::Lying

      posture.step(body(nil, nil), 10.seconds, start + 20.seconds).should be_nil
      posture.step(RECLINED, 10.seconds, start + 21.seconds).should be_nil
      posture.step(RECLINED, 10.seconds, start + 30.seconds).should be_nil
      posture.pose.should eq Anchor::Pose::Lying

      # 起き上がれば、途切れた後でも起きたと確定する。
      posture.step(STANDING, 10.seconds, start + 31.seconds)
      posture.step(STANDING, 10.seconds, start + 31.seconds + Anchor::Posture::RISE_AFTER).should eq Anchor::Pose::Upright
    end

    it "横になった形が見えている間に settle を呼ぶと、知らせずに寝たと確定する" do
      posture = Anchor::Posture.new
      start = Time.instant
      posture.step(STANDING, 10.seconds, start)
      posture.settle
      posture.pose.should_not eq Anchor::Pose::Lying

      posture.step(LYING, 10.seconds, start + 1.second)
      posture.settle
      posture.pose.should eq Anchor::Pose::Lying
      posture.step(LYING, 10.seconds, start + 20.seconds).should be_nil
      posture.step(STANDING, 10.seconds, start + 21.seconds)
      posture.step(STANDING, 10.seconds, start + 21.seconds + Anchor::Posture::RISE_AFTER).should eq Anchor::Pose::Upright
    end

    it "途中で起き上がったら、数え直す" do
      posture = Anchor::Posture.new
      start = Time.instant
      posture.step(LYING, 10.seconds, start)
      posture.step(STANDING, 10.seconds, start + 5.seconds)
      posture.step(LYING, 10.seconds, start + 6.seconds)
      posture.step(LYING, 10.seconds, start + 12.seconds)
      posture.pose.should_not eq Anchor::Pose::Lying
      posture.step(LYING, 10.seconds, start + 16.seconds).should eq Anchor::Pose::Lying
    end

    it "起き上がりは、寝たときより短い長さで確定する" do
      posture = Anchor::Posture.new
      start = Time.instant
      posture.step(LYING, 1.second, start)
      posture.step(LYING, 1.second, start + 1.second)
      posture.step(STANDING, 1.second, start + 2.seconds).should be_nil
      posture.step(STANDING, 1.second, start + 2.seconds + Anchor::Posture::RISE_AFTER).should eq Anchor::Pose::Upright
    end

    it "位置が読めない間は、確定した姿勢を保つ" do
      posture = Anchor::Posture.new
      start = Time.instant
      posture.step(LYING, 1.second, start)
      posture.step(LYING, 1.second, start + 1.second)
      posture.step(body(nil, nil), 1.second, start + 2.seconds).should be_nil
      posture.step(body(nil, nil), 1.second, start + 60.seconds).should be_nil
      posture.pose.should eq Anchor::Pose::Lying
    end
  end

  describe ".heading" do
    it "頭から足を見た水平の向きを返す" do
      Anchor::Posture.heading(LYING).not_nil!.should be_close(0.0, 1e-9)
      turned = body({0.0, 0.5, 0.0}, {0.7, 0.45, 0.0}, {1.6, 0.45, 0.0})
      Anchor::Posture.heading(turned).not_nil!.should be_close(Math::PI / 2, 1e-9)
    end

    it "足が無ければ、頭から腰への向きを返す" do
      Anchor::Posture.heading(body({0.0, 0.5, 0.0}, {-0.7, 0.45, 0.0})).not_nil!.should be_close(-Math::PI / 2, 1e-9)
    end

    it "立っていて向きを決められなければ nil を返す" do
      Anchor::Posture.heading(STANDING).should be_nil
    end
  end
end

# 鉛直軸まわりに angle だけ回した姿勢の行列。機器の軸は空間の軸と揃っているものとする。
private def yawed(angle : Float64) : StaticArray(Float32, 12)
  c = Math.cos(angle).to_f32
  s = Math.sin(angle).to_f32
  StaticArray[c, 0_f32, s, 0_f32, 0_f32, 1_f32, 0_f32, 0_f32, -s, 0_f32, c, 0_f32]
end

describe Anchor::Space do
  it "同じ姿勢を 2 つの空間で読んだものから、向きの違いを求める" do
    Anchor::Space.yaw_offset(yawed(0.3), yawed(1.0)).not_nil!.should be_close(0.7, 1e-6)
    Anchor::Space.yaw_offset(yawed(1.0), yawed(0.3)).not_nil!.should be_close(-0.7, 1e-6)
  end

  it "境目をまたぐ違いは、-π から π へ畳む" do
    Anchor::Space.yaw_offset(yawed(-3.0), yawed(3.0)).not_nil!.should be_close(6.0 - 2.0 * Math::PI, 1e-6)
  end

  it "仰向けで前の軸が真上を向いていても、水平に寝ている軸で測る" do
    # 機器の z 軸を真上へ向け、x 軸を水平に置く。
    up = ->(angle : Float64) do
      c = Math.cos(angle).to_f32
      s = Math.sin(angle).to_f32
      StaticArray[c, s, 0_f32, 0_f32, 0_f32, 0_f32, 1_f32, 0_f32, -s, c, 0_f32, 0_f32]
    end
    Anchor::Space.yaw_offset(up.call(0.2), up.call(0.9)).not_nil!.should be_close(0.7, 1e-6)
  end

  it "数でない値があれば nil を返す" do
    broken = yawed(0.0)
    broken[0] = Float32::NAN
    Anchor::Space.yaw_offset(broken, yawed(0.0)).should be_nil
  end
end
