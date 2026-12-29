require "../spec_helper"
require "../../src/marker/usecase"

private class FakeMarker < Marker::Repository
  property body : Marker::Body
  property? accept : Bool = true
  getter shown = [] of Marker::Placement
  getter alphas = [] of Float64
  getter hidden = 0
  getter asked = [] of {Array(Int32), Array(Int32)}

  def initialize(@body)
  end

  def body(hips : Array(Int32), feet : Array(Int32)) : Marker::Body
    @asked << {hips, feet}
    @body
  end

  def show(pixels : Bytes, width : Int32, height : Int32, placement : Marker::Placement) : Bool
    return false unless accept?
    @shown << placement
    true
  end

  def fade(alpha : Float64) : Nil
    @alphas << alpha
  end

  def hide : Nil
    @hidden += 1
  end
end

private def lying : Marker::Body
  Marker::Body.new(
    Marker::Point.new(0.0, 0.5, 0.0),
    Marker::Point.new(0.0, 0.45, 0.7),
    Marker::Point.new(0.0, 0.4, 1.6),
  )
end

describe Marker::Image do
  it "画像の大きさぶんの RGBA を返す" do
    pixels = Marker::Image.arrow
    pixels.size.should eq Marker::Image::WIDTH * Marker::Image::HEIGHT * 4
  end

  it "矢印の軸は濃く、板の中は薄く、板の外は透明である" do
    pixels = Marker::Image.arrow
    alpha = ->(x : Int32, y : Int32) { pixels[(y * Marker::Image::WIDTH + x) * 4 + 3] }

    alpha.call(64, 200).should be > 230_u8
    alpha.call(24, 200).should be_close(64, 3)
    alpha.call(0, 0).should eq 0_u8
    alpha.call(127, 383).should eq 0_u8
  end

  it "矢印の先が画像の上にある" do
    pixels = Marker::Image.arrow
    alpha = ->(x : Int32, y : Int32) { pixels[(y * Marker::Image::WIDTH + x) * 4 + 3] }

    # 先の近くでは軸の左右に矢じりがあり、根元の近くには無い。
    alpha.call(48, 80).should be > 230_u8
    alpha.call(48, 300).should be < 80_u8
  end
end

describe Marker::Usecase do
  describe ".place" do
    it "腰から足への向きへ、体の少し下に板を置く" do
      placement = Marker::Usecase.place(lying).not_nil!
      m = placement.matrix

      # 板の上の向き（2 列目）が +Z、表（3 列目）が真上を向く。
      {m[1], m[5], m[9]}.should eq({0_f32, 0_f32, 1_f32})
      {m[2], m[6], m[10]}.should eq({0_f32, 1_f32, 0_f32})
      # 右手系になるように、右の向き（1 列目）は -X になる。
      {m[0], m[4], m[8]}.should eq({-1_f32, 0_f32, 0_f32})

      # 腰と足のあいだに置く。長さは腰から足までの 0.9 m。
      m[3].should be_close(0.0, 1e-6)
      m[11].should be_close(0.7 + 0.45, 1e-6)
      m[7].should be_close(0.4 - Marker::Usecase::DROP, 1e-6)
      placement.width_m.should be_close(0.3, 1e-6)
    end

    it "斜めに寝ていれば、その向きへ回す" do
      body = Marker::Body.new(nil, Marker::Point.new(1.0, 0.4, 1.0), Marker::Point.new(2.0, 0.4, 1.0))
      m = Marker::Usecase.place(body).not_nil!.matrix
      {m[1], m[5], m[9]}.should eq({1_f32, 0_f32, 0_f32})
      {m[0], m[4], m[8]}.should eq({0_f32, 0_f32, 1_f32})
    end

    it "足が無ければ、頭から腰への向きを使う" do
      body = Marker::Body.new(Marker::Point.new(0.0, 0.5, 0.0), Marker::Point.new(0.7, 0.45, 0.0), nil)
      placement = Marker::Usecase.place(body).not_nil!
      placement.matrix[1].should eq 1_f32
      placement.matrix[3].should be_close(0.7 + 0.45, 1e-6)
    end

    it "腰が無いか、向きが定まらなければ置かない" do
      Marker::Usecase.place(Marker::Body.new(Marker::Point.new(0.0, 0.5, 0.0), nil, Marker::Point.new(0.0, 0.4, 1.6))).should be_nil
      # 立っていて、腰の真下に足がある。
      standing = Marker::Body.new(
        Marker::Point.new(0.0, 1.6, 0.0), Marker::Point.new(0.0, 1.0, 0.0), Marker::Point.new(0.05, 0.1, 0.0))
      Marker::Usecase.place(standing).should be_nil
    end
  end

  it "出してから設定の秒数で消し、最後の 1 秒で薄くする" do
    repository = FakeMarker.new(lying)
    marker = Marker::Usecase.new(repository)
    start = Time.instant

    marker.show([5], [6, 7], 5.seconds, start).should be_true
    repository.asked.should eq [{[5], [6, 7]}]
    repository.shown.size.should eq 1
    marker.visible?.should be_true

    marker.step(start + 3.seconds)
    repository.alphas.should eq [1.0]

    marker.step(start + 4.5.seconds)
    repository.alphas.last.should be_close(0.5, 1e-6)

    marker.step(start + 5.seconds)
    repository.hidden.should eq 1
    marker.visible?.should be_false
  end

  it "出している間は、体の今の位置へ置き直す" do
    repository = FakeMarker.new(lying)
    marker = Marker::Usecase.new(repository)
    start = Time.instant
    marker.show([5], [6, 7], 5.seconds, start).should be_true
    first = repository.shown.last

    # 間隔が空くまでは置き直さない。
    marker.step(start + 50.milliseconds)
    repository.shown.size.should eq 1

    body = repository.body
    feet = body.feet.not_nil!
    hips = body.hips.not_nil!
    repository.body = Marker::Body.new(body.head, hips, Marker::Point.new(hips.x + 0.9, feet.y, hips.z))
    marker.step(start + 150.milliseconds)
    repository.shown.size.should eq 2
    repository.shown.last.should_not eq first

    # 向きを決められない間は、前の置き場所のままにする。
    repository.body = Marker::Body.new(nil, nil, nil)
    marker.step(start + 300.milliseconds)
    repository.shown.size.should eq 2
  end

  it "秒数が 0 なら出さない" do
    repository = FakeMarker.new(lying)
    marker = Marker::Usecase.new(repository)

    marker.show([5], [6], Time::Span.zero).should be_false
    repository.shown.should be_empty
  end

  it "出せなかったら、消す処理もしない" do
    repository = FakeMarker.new(lying)
    repository.accept = false
    marker = Marker::Usecase.new(repository)
    start = Time.instant

    marker.show([5], [6], 5.seconds, start).should be_false
    marker.step(start + 10.seconds)
    repository.hidden.should eq 0
  end
end

describe "Marker::Usecase の、向きを決めている間の矢印" do
  it "腰から、決めようとしている向きへ矢印を伸ばす" do
    placement = Marker::Usecase.place_along(lying, Math::PI / 2).not_nil!
    matrix = placement.matrix
    # 板の上（矢印の向く先）は +X を向く。
    matrix[1].should be_close(1.0, 1e-6)
    matrix[9].should be_close(0.0, 1e-6)
    # 中心は、腰から長さの半分だけ進んだ所にある。
    matrix[3].should be_close(Marker::Usecase::DEFAULT_LENGTH / 2, 1e-6)
    matrix[11].should be_close(0.7, 1e-6)
    matrix[7].should be_close(0.4 - Marker::Usecase::DROP, 1e-6)
  end

  it "腰が無ければ頭から伸ばし、頭も無ければ置かない" do
    body = Marker::Body.new(Marker::Point.new(1.0, 0.5, 2.0), nil, nil)
    placement = Marker::Usecase.place_along(body, 0.0).not_nil!
    placement.matrix[3].should be_close(1.0, 1e-6)
    placement.matrix[11].should be_close(2.0 + Marker::Usecase::DEFAULT_LENGTH / 2, 1e-6)
    Marker::Usecase.place_along(Marker::Body.new(nil, nil, nil), 0.0).should be_nil
  end

  it "出している間は時間で消さず、向きが変わるか間隔が空いたら置き直す" do
    repository = FakeMarker.new(lying)
    usecase = Marker::Usecase.new(repository)
    start = Time.instant

    usecase.preview(0.0, [1], [2, 3], start).should be_true
    usecase.previewing?.should be_true
    repository.shown.size.should eq 1
    repository.asked.last.should eq({[1], [2, 3]})

    usecase.preview(0.0, [1], [2, 3], start + 10.milliseconds)
    repository.shown.size.should eq 1
    # 向きが変わっても、置き直す間隔までは待つ。コントローラーで動かしている間は毎拍変わる。
    usecase.preview(0.1, [1], [2, 3], start + 20.milliseconds)
    repository.shown.size.should eq 1
    usecase.preview(0.1, [1], [2, 3], start + Marker::Usecase::TURN_INTERVAL)
    repository.shown.size.should eq 2
    usecase.preview(0.1, [1], [2, 3], start + Marker::Usecase::TURN_INTERVAL + Marker::Usecase::FOLLOW_INTERVAL)
    repository.shown.size.should eq 3

    usecase.step(start + 1.hour)
    usecase.visible?.should be_true
    repository.hidden.should eq 0
  end

  it "やめたら消す。出していなければ何もしない" do
    repository = FakeMarker.new(lying)
    usecase = Marker::Usecase.new(repository)
    usecase.end_preview
    repository.hidden.should eq 0

    usecase.preview(0.0, [1], [] of Int32)
    usecase.end_preview
    repository.hidden.should eq 1
    usecase.visible?.should be_false
  end

  it "固定した向きの矢印を出したら、そちらへ切り替わり、やめても消さない" do
    repository = FakeMarker.new(lying)
    usecase = Marker::Usecase.new(repository)
    start = Time.instant
    usecase.preview(1.0, [1], [2], start)
    usecase.show([1], [2], 5.seconds, start).should be_true
    usecase.previewing?.should be_false
    usecase.end_preview
    repository.hidden.should eq 0
    usecase.step(start + 6.seconds)
    repository.hidden.should eq 1
  end
end
