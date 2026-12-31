require "../spec_helper"
require "../../src/height/models"

describe Height::HmdSample do
  position = Height::Position.new(0.0, 1.0, 0.0)

  it "つながっていて姿勢が有効で Running_OK のときだけ信じる" do
    Height::HmdSample.new(position, 200, true, true).tracked?.should be_true
    Height::HmdSample.new(position, 200, false, true).tracked?.should be_false
    Height::HmdSample.new(position, 200, true, false).tracked?.should be_false
  end

  # openhouse はロストの間も姿勢を有効なまま返す。
  it "姿勢が有効でも Running_OutOfRange ならロストと見る" do
    Height::HmdSample.new(position, 201, true, true).tracked?.should be_false
  end

  it "位置が数値でなければ信じない" do
    broken = Height::Position.new(0.0, Float64::NAN, 0.0)
    Height::HmdSample.new(broken, 200, true, true).tracked?.should be_false
  end
end

describe Height::ZeroPose do
  describe "#at_height_of" do
    it "高さだけを相手に合わせ、水平の位置は変えない" do
      here = Height::ZeroPose.new(StaticArray[
        1_f32, 0_f32, 0_f32, 0.5_f32,
        0_f32, 1_f32, 0_f32, 2_f32,
        0_f32, 0_f32, 1_f32, -0.3_f32,
      ])
      there = Height::ZeroPose.new(StaticArray[
        1_f32, 0_f32, 0_f32, 1.5_f32,
        0_f32, 1_f32, 0_f32, 0.6_f32,
        0_f32, 0_f32, 1_f32, 0.9_f32,
      ])

      moved = here.at_height_of(there)

      moved.translation.x.should be_close(0.5, 1e-6)
      moved.translation.y.should be_close(0.6, 1e-6)
      moved.translation.z.should be_close(-0.3, 1e-6)
      moved.lift_from(there).should be_close(0.0, 1e-6)
    end
  end

  describe "#raised" do
    it "回転が無ければ平行移動の高さだけが動く" do
      pose = Height::ZeroPose.identity.raised(0.4)

      pose.translation.x.should eq 0.0
      pose.translation.y.should be_close(0.4, 1e-6)
      pose.translation.z.should eq 0.0
    end

    # 生の空間の軸はスタンディング空間の軸と揃っているとは限らない。
    it "回転があれば、スタンディング空間の上向きに沿って動く" do
      # x 軸まわりに 90 度回した行列。スタンディング空間の上は、生の空間の z にあたる。
      rotated = Height::ZeroPose.new(StaticArray[
        1_f32, 0_f32, 0_f32, 0.5_f32,
        0_f32, 0_f32, -1_f32, 1_f32,
        0_f32, 1_f32, 0_f32, 2_f32,
      ])

      pose = rotated.raised(0.25)

      pose.translation.x.should be_close(0.5, 1e-6)
      pose.translation.y.should be_close(1.0, 1e-6)
      pose.translation.z.should be_close(2.25, 1e-6)
    end

    it "回転の部分は変えない" do
      pose = Height::ZeroPose.identity.raised(1.0)
      [0, 1, 2, 4, 5, 6, 8, 9, 10].each do |index|
        pose.m[index].should eq Height::ZeroPose.identity.m[index]
      end
    end
  end

  describe "#plausible?" do
    it "回転が単位ベクトルで平行移動が部屋の大きさなら受け入れる" do
      Height::ZeroPose.identity.raised(2.1).plausible?.should be_true
    end

    # ユニバースが決まる前に読むと、全要素が 0 の行列が返ることがある。
    it "全要素が 0 の行列は受け入れない" do
      Height::ZeroPose.new(StaticArray(Float32, 12).new(0_f32)).plausible?.should be_false
    end

    it "遠く離れた平行移動は受け入れない" do
      Height::ZeroPose.identity.raised(95_000.0).plausible?.should be_false
    end

    it "数値でない要素があれば受け入れない" do
      values = Height::ZeroPose.identity.m
      values[7] = Float32::NAN
      Height::ZeroPose.new(values).plausible?.should be_false
    end
  end
end
