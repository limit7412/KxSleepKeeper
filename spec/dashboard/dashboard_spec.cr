require "../spec_helper"
require "../../src/dashboard/presenter"
require "../../src/dashboard/usecase"
require "../../src/runtime/i18n"

# 描いた文字を記録するだけの Canvas。抽象メソッドの既定値の書き方を合わせるため、同じモジュールの中に置く。
# 幅は 1 文字を字の大きさの半分として数える。
module Dashboard
  class RecordingCanvas < Canvas
    getter texts = [] of String
    getter width : Int32
    getter height : Int32

    def initialize(@width = View::WIDTH, @height = View::HEIGHT)
    end

    def clear(color : Color) : Nil
    end

    def fill_rect(x : Float64, y : Float64, w : Float64, h : Float64, color : Color, radius : Float64 = 0.0) : Nil
    end

    def stroke_rect(x : Float64, y : Float64, w : Float64, h : Float64, color : Color, radius : Float64 = 0.0, line : Float64 = 2.0) : Nil
    end

    def line(x1 : Float64, y1 : Float64, x2 : Float64, y2 : Float64, color : Color, width : Float64 = 2.0) : Nil
    end

    def arc(cx : Float64, cy : Float64, radius : Float64, from : Float64, to : Float64, color : Color, width : Float64 = 2.0) : Nil
    end

    def text(x : Float64, y : Float64, text : String, size : Float64, color : Color, bold : Bool = false, align : Align = Align::Left) : Nil
      @texts << text
    end

    def text_width(text : String, size : Float64, bold : Bool = false) : Float64
      text.size * size / 2
    end

    def rgba : Bytes
      Bytes.new(@width * @height * 4)
    end
  end
end

private class FakeOverlay < Dashboard::OverlayRepository
  property? running : Bool = true
  property? quit : Bool = false
  property? accept_raw : Bool = true
  getter? opened : Bool = false
  getter created = [] of String
  getter destroyed = [] of UInt64
  getter frames = 0
  getter thumbnails = [] of {Int32, Int32}
  # 次に読まれたときに返すクリック。
  property clicks = [] of Dashboard::Click

  def open : Bool
    @opened = running?
  end

  def close : Nil
    @opened = false
  end

  def create_dashboard(key : String, name : String, width_m : Float32) : UInt64?
    @created << key
    7_u64
  end

  def destroy(handle : UInt64) : Nil
    @destroyed << handle
  end

  def set_raw(handle : UInt64, pixels : Bytes, width : Int32, height : Int32) : Bool
    @frames += 1 if accept_raw?
    accept_raw?
  end

  def set_thumbnail(pixels : Bytes, width : Int32, height : Int32) : Bool
    @thumbnails << {width, height}
    true
  end

  def enable_pointer(handle : UInt64, width : Int32, height : Int32) : Bool
    true
  end

  def enable_close(handle : UInt64) : Bool
    true
  end

  def input(handle : UInt64, height : Int32) : Dashboard::Input
    taken = @clicks
    @clicks = [] of Dashboard::Click
    Dashboard::Input.new(taken, closed: false)
  end

  def show_keyboard(handle : UInt64, description : String, text : String, multiline : Bool) : Bool
    false
  end

  def visible?(handle : UInt64) : Bool
    true
  end

  def quit_requested? : Bool
    quit?
  end
end

private def translate
  ->(key : String, vars : Hash(String, String)) { Runtime::I18n.t(key, vars) }
end

private def state(
  phase = Height::Usecase::Phase::Tracking, mode = Height::Mode::Observe, lost_count = 0,
  remembered : Float64? = nil, oyasumivr = OyasumiVR::Status::Disabled, notice = "",
  history = [] of Height::Record,
)
  Dashboard::State.new(
    phase: phase, mode: mode, lost_count: lost_count, remembered_height: remembered,
    oyasumivr: oyasumivr, notice: notice, history: history)
end

private def entry(outcome : Height::Outcome, delta = 0.25, lost_for = 12.seconds, at = Time.local(2026, 1, 2, 3, 4))
  Height::Record.new(at, outcome, lost_for, delta)
end

private def snapshot(**args)
  Dashboard::Presenter.new(translate).snapshot(state(**args))
end

private def view
  Dashboard::View.new(->(key : String) { Runtime::I18n.t(key) })
end

# タブを進めるための一式。snapshot は差し替えられるように箱へ入れる。
private class Rig
  getter overlay = FakeOverlay.new
  getter pressed = [] of String
  property snapshot : Dashboard::Snapshot
  property? canvas_available : Bool = true
  getter usecase : Dashboard::Usecase
  getter start = Time.instant

  def initialize(@snapshot : Dashboard::Snapshot, icon : Bool = true)
    @usecase = uninitialized Dashboard::Usecase
    @usecase = Dashboard::Usecase.new(
      @overlay,
      Dashboard::View.new(->(key : String) { Runtime::I18n.t(key) }),
      "KxSleepKeeper",
      -> { (canvas_available? ? Dashboard::RecordingCanvas.new : nil).as(Dashboard::Canvas?) },
      -> { @snapshot },
      -> { (icon ? Dashboard::RecordingCanvas.new(Dashboard::Icon::SIZE, Dashboard::Icon::SIZE) : nil).as(Dashboard::Canvas?) },
      ->(action : String) { @pressed << action; nil },
    )
  end

  def tick(after : Time::Span = Time::Span.zero) : Nil
    @usecase.tick(@start + after)
  end
end

describe Dashboard::Presenter do
  before_each { Runtime::I18n.locale = "ja" }

  it "トラッキング、高さの保護、睡眠モードの順に札を出す" do
    cards = snapshot.cards
    cards.map(&.title).should eq(["HMD のトラッキング", "高さの保護", "睡眠モード"])
    cards.map(&.value).should eq(["正常", "記録のみ", "連携オフ"])
  end

  it "トラッキングを失っている間は、注意の色でそう出す" do
    card = snapshot(phase: Height::Usecase::Phase::Lost, lost_count: 3).cards[0]
    card.value.should eq("ロスト中")
    card.tone.should eq(Dashboard::Tone::Warn)
    card.detail.should eq("ロスト 3 回")
  end

  it "記憶した高さがあれば、高さの保護の札に出す" do
    snapshot.cards[1].detail.should eq("高さは未記憶")
    snapshot(remembered: 0.4321).cards[1].detail.should eq("記憶した高さ 0.43 m")
  end

  it "自動で復元する設定は、働いている色で出す" do
    card = snapshot(mode: Height::Mode::Restore).cards[1]
    card.value.should eq("自動で復元")
    card.tone.should eq(Dashboard::Tone::Ok)
  end

  it "OyasumiVR を見つけていないことと、睡眠中であることを出す" do
    snapshot(oyasumivr: OyasumiVR::Status::NotFound).cards[2].tone.should eq(Dashboard::Tone::Warn)
    asleep = snapshot(oyasumivr: OyasumiVR::Status::Asleep).cards[2]
    asleep.value.should eq("睡眠中")
    asleep.tone.should eq(Dashboard::Tone::Ok)
  end

  it "高さを記憶するボタンと復元するボタンを出す" do
    snapshot.buttons.map(&.action).should eq([
      Dashboard::Presenter::ACTION_REMEMBER, Dashboard::Presenter::ACTION_RESTORE,
    ])
  end

  it "記録は新しいものを上に、ロストの長さと高さの差を付けて出す" do
    rows = snapshot(history: [
      entry(Height::Outcome::Observed, delta: 0.25),
      entry(Height::Outcome::Corrected, delta: -0.4, lost_for: 90.seconds),
    ]).rows
    rows.map(&.label).should eq(["復元", "ずれを記録"])
    rows[0].text.should eq("90 秒のロスト。高さの差 -0.40 m を戻しました")
    rows[1].text.should eq("12 秒のロスト。高さの差は +0.25 m（記録のみ）")
  end

  it "どの結末にも、行の文言がある" do
    Height::Outcome.each do |outcome|
      row = snapshot(history: [entry(outcome)]).rows[0]
      row.label.should_not start_with("dashboard.")
      row.text.should_not start_with("dashboard.")
      row.text.should_not contain("{")
    end
  end

  it "書き直せなかった記録は、失敗の色で出す" do
    snapshot(history: [entry(Height::Outcome::WriteFailed)]).rows[0].label_tone.should eq(Dashboard::Tone::Ng)
  end

  it "英語でも、どの文言も引ける" do
    Runtime::I18n.locale = "en"
    result = snapshot(history: Height::Outcome.values.map { |outcome| entry(outcome) }, remembered: 1.0)
    texts = result.cards.flat_map { |card| [card.title, card.value, card.detail] } +
            result.buttons.map(&.label) + result.rows.flat_map { |row| [row.label, row.text] }
    texts.each { |text| text.should_not match(/\A(dashboard|tray)\./) }
  end
end

describe Dashboard::View do
  before_each { Runtime::I18n.locale = "ja" }

  it "札、ボタン、記録を描き、ボタンの場所を返す" do
    canvas = Dashboard::RecordingCanvas.new
    hits = view.render(canvas, snapshot(notice: "03:04 高さを復元しました", history: [entry(Height::Outcome::Observed)]))
    canvas.texts.should contain("KxSleepKeeper")
    canvas.texts.should contain("HMD のトラッキング")
    canvas.texts.should contain("03:04 高さを復元しました")
    canvas.texts.should contain("ずれを記録")
    hits.map(&.action).should eq([Dashboard::Presenter::ACTION_REMEMBER, Dashboard::Presenter::ACTION_RESTORE])
  end

  it "記録が無ければそう出す" do
    canvas = Dashboard::RecordingCanvas.new
    view.render(canvas, snapshot)
    canvas.texts.should contain("まだ記録がありません")
  end

  it "枠に入り切らない記録は描かない" do
    canvas = Dashboard::RecordingCanvas.new
    history = Array.new(40) { entry(Height::Outcome::Observed) }
    view.render(canvas, snapshot(history: history))
    canvas.texts.count("ずれを記録").should eq(view.visible_rows)
    view.visible_rows.should be > 0
  end

  it "枠に収まらない文言は末尾を切る" do
    canvas = Dashboard::RecordingCanvas.new
    view.render(canvas, snapshot(notice: "あ" * 400))
    canvas.texts.any? { |text| text.starts_with?("あ") && text.ends_with?("…") }.should be_true
  end
end

describe Dashboard::Usecase do
  before_each { Runtime::I18n.locale = "ja" }

  it "SteamVR につながったらタブを作って描く" do
    rig = Rig.new(snapshot)
    rig.tick
    rig.overlay.created.should eq([Dashboard::Usecase::OVERLAY_KEY])
    rig.overlay.frames.should eq(1)
    rig.overlay.thumbnails.should eq([{Dashboard::Icon::SIZE, Dashboard::Icon::SIZE}])
    rig.usecase.active?.should be_true
  end

  it "アイコンの描画先が無ければ、アイコンを付けずにタブを出す" do
    rig = Rig.new(snapshot, icon: false)
    rig.tick
    rig.overlay.thumbnails.should be_empty
    rig.overlay.frames.should eq(1)
  end

  it "状態が変わったときだけ描き直す" do
    rig = Rig.new(snapshot)
    rig.tick
    rig.tick(2.seconds)
    rig.overlay.frames.should eq(1)

    rig.snapshot = snapshot(phase: Height::Usecase::Phase::Lost)
    rig.tick(4.seconds)
    rig.overlay.frames.should eq(2)
  end

  it "渡せなかった画面は、次の機会に描き直す" do
    rig = Rig.new(snapshot)
    rig.overlay.accept_raw = false
    rig.tick
    rig.overlay.frames.should eq(0)

    rig.overlay.accept_raw = true
    rig.tick(2.seconds)
    rig.overlay.frames.should eq(1)
  end

  it "ボタンが押されたら、その操作を伝える" do
    rig = Rig.new(snapshot)
    rig.tick
    x = Dashboard::View::MARGIN + 10.0
    y = Dashboard::View::BUTTON_TOP + 10.0
    rig.overlay.clicks = [Dashboard::Click.new(x, y)]
    rig.tick(10.milliseconds)
    rig.pressed.should eq([Dashboard::Presenter::ACTION_REMEMBER])
  end

  it "ボタンの外を押されても何も伝えない" do
    rig = Rig.new(snapshot)
    rig.tick
    rig.overlay.clicks = [Dashboard::Click.new(5.0, 5.0)]
    rig.tick(10.milliseconds)
    rig.pressed.should be_empty
  end

  it "SteamVR が動いていなければ、間隔を空けてつなぎ直す" do
    rig = Rig.new(snapshot)
    rig.overlay.running = false
    rig.tick
    rig.overlay.created.should be_empty

    rig.overlay.running = true
    rig.tick(1.second)
    rig.overlay.created.should be_empty
    rig.tick(Dashboard::Usecase::RETRY_INTERVAL + 1.second)
    rig.overlay.created.size.should eq(1)
  end

  it "SteamVR が終了するときはタブを手放す" do
    rig = Rig.new(snapshot)
    rig.tick
    rig.overlay.quit = true
    rig.tick(1.second)
    rig.usecase.active?.should be_false
  end

  it "描画先を作れなければ、タブを消して以後は何もしない" do
    rig = Rig.new(snapshot)
    rig.canvas_available = false
    rig.tick
    rig.usecase.active?.should be_false
    rig.overlay.destroyed.should eq([7_u64])

    rig.canvas_available = true
    rig.tick(Dashboard::Usecase::RETRY_INTERVAL * 2)
    rig.overlay.created.size.should eq(1)
  end

  it "止めたらタブを消す" do
    rig = Rig.new(snapshot)
    rig.tick
    rig.usecase.stop
    rig.overlay.destroyed.should eq([7_u64])
  end
end

describe Dashboard::Icon do
  it "版の名前に -test が付くときだけ、色を入れ替える" do
    Dashboard::Icon.inverted?("0.1.0").should be_false
    Dashboard::Icon.inverted?("0.1.0-test3").should be_true
  end
end
