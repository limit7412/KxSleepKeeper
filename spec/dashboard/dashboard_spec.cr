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
  # 次に読まれたときに返す、キーボードで打った文字。
  property typed : String? = nil
  # キーボードを出せるか。
  property? keyboard : Bool = true
  # キーボードを出したときの、欄の説明と最初から入っていた文字。
  getter keyboards = [] of {String, String}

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
    typed = @typed
    @typed = nil
    Dashboard::Input.new(taken, typed: typed, closed: false)
  end

  def show_keyboard(handle : UInt64, description : String, text : String, multiline : Bool) : Bool
    @keyboards << {description, text} if keyboard?
    keyboard?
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
  getter changed = [] of {String, Int32}
  getter inputs = [] of {String, String}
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
      change: ->(key : String, direction : Int32) { @changed << {key, direction}; nil },
      input: ->(key : String, text : String) { @inputs << {key, text}; nil },
    )
    @clock = Time::Span.zero
  end

  # 画面の位置を押し、1 拍進める。
  def click(x : Float64, y : Float64) : Nil
    @overlay.clicks = [Dashboard::Click.new(x, y)]
    @clock += 10.milliseconds
    tick(@clock)
  end

  # 直前に描いた画面で、その行動を持つ場所を押す。
  def act(action : String) : Nil
    @usecase.act(action)
    @clock += 2.seconds
    tick(@clock)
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

# 設定のタブを 2 つ持つ、設定のページの確認に使う内容。
private def with_settings(dirty = false)
  tabs = [
    Dashboard::SettingsTab.new("height", "高さの保護", [
      Dashboard::Setting.new("height.mode", "動かし方", Dashboard::SettingKind::Choice, value: "記録のみ"),
      Dashboard::Setting.new("height.settle_seconds", "復帰後に待つ秒数", Dashboard::SettingKind::Stepper, value: "5.0", edit: "5.0"),
    ]),
    Dashboard::SettingsTab.new("anchor", "足アンカー", [
      Dashboard::Setting.new("anchor.enabled", "足の向きの固定を使う", Dashboard::SettingKind::Toggle, on: true),
    ]),
  ]
  bar = Dashboard::SettingsBar.new(dirty: dirty, buttons: [
    Dashboard::Setting.new(Dashboard::SETTINGS_SAVE, "保存", Dashboard::SettingKind::Button, value: "primary", on: true),
  ])
  snapshot.copy_with(settings: tabs, settings_bar: bar)
end

# 見出しの右端にある、設定を開くボタンと戻るボタンの中心。
private def header_button
  {Dashboard::View::WIDTH - Dashboard::View::MARGIN - Dashboard::View::HEADER_BUTTON_W / 2, 44.0}
end

describe "Dashboard の設定のページ" do
  before_each { Runtime::I18n.locale = "ja" }
  after_each { Runtime::I18n.locale = Runtime::I18n::DEFAULT_LOCALE }

  it "設定の項目が無ければ、設定のボタンを出さない" do
    canvas = Dashboard::RecordingCanvas.new
    hits = view.render(canvas, snapshot)
    canvas.texts.should_not contain("設定")
    hits.map(&.action).should_not contain(Dashboard::View::ACTION_OPEN_SETTINGS)
  end

  it "設定のボタンを押すと設定のページへ移り、先頭のタブの行を出す" do
    rig = Rig.new(with_settings)
    rig.tick
    rig.click(*header_button)
    rig.usecase.page.should eq(Dashboard::Page::Settings)

    canvas = Dashboard::RecordingCanvas.new
    view.render(canvas, with_settings, Dashboard::Page::Settings)
    canvas.texts.should contain("動かし方")
    canvas.texts.should contain("保存")
    canvas.texts.should_not contain("足の向きの固定を使う")
    canvas.texts.should_not contain("直近の記録")
  end

  it "タブを押すと、そのタブの行を出す" do
    rig = Rig.new(with_settings)
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    rig.act("tab:anchor")
    rig.usecase.tab.should eq("anchor")

    canvas = Dashboard::RecordingCanvas.new
    view.render(canvas, with_settings, Dashboard::Page::Settings, "anchor")
    canvas.texts.should contain("足の向きの固定を使う")
    canvas.texts.should_not contain("動かし方")
  end

  it "行を押すと、項目の名前と向きを伝える" do
    rig = Rig.new(with_settings)
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    hits = view.render(Dashboard::RecordingCanvas.new, with_settings, Dashboard::Page::Settings)
    hit = hits.find { |candidate| candidate.action == "set:height.mode:1" } || raise "押せる場所が無い"
    rig.click(hit.x + hit.w / 2, hit.y + hit.h / 2)

    rig.changed.should eq([{"height.mode", 1}])
    rig.pressed.should be_empty
  end

  it "値を押すとキーボードを出し、打った文字を項目の名前と一緒に伝える" do
    rig = Rig.new(with_settings)
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    rig.act("edit:height.settle_seconds")
    rig.overlay.keyboards.should eq([{"復帰後に待つ秒数", "5.0"}])
    rig.usecase.editing.should eq("height.settle_seconds")

    rig.overlay.typed = "7.5"
    rig.tick(1.minute)
    rig.inputs.should eq([{"height.settle_seconds", "7.5"}])
    rig.usecase.editing.should be_nil
  end

  it "保存していない変更があるときは、戻るを 2 回押すまで戻らない。戻るときは変更を捨てる" do
    rig = Rig.new(with_settings(dirty: true))
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    rig.click(*header_button)
    rig.usecase.page.should eq(Dashboard::Page::Settings)
    rig.changed.should be_empty

    rig.click(*header_button)
    rig.usecase.page.should eq(Dashboard::Page::Status)
    rig.changed.should eq([{Dashboard::SETTINGS_DISCARD, 0}])
  end

  it "戻るのあとに別の操作を挟んだら、もう一度知らせるところから始める" do
    rig = Rig.new(with_settings(dirty: true))
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    rig.act(Dashboard::View::ACTION_CLOSE_SETTINGS)
    rig.act("tab:anchor")
    rig.act(Dashboard::View::ACTION_CLOSE_SETTINGS)
    rig.usecase.page.should eq(Dashboard::Page::Settings)
  end

  it "変更が無ければ、戻るを 1 回押すと状態のページへ戻る" do
    rig = Rig.new(with_settings)
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    rig.click(*header_button)
    rig.usecase.page.should eq(Dashboard::Page::Status)
    rig.changed.should be_empty
  end

  it "タブを作り直したら、状態のページから始める" do
    rig = Rig.new(with_settings)
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    rig.overlay.quit = true
    rig.tick(1.minute)
    rig.overlay.quit = false
    rig.tick(3.minutes)
    rig.usecase.active?.should be_true
    rig.usecase.page.should eq(Dashboard::Page::Status)
  end
end

private def with_guide
  guide = [
    Dashboard::GuideTab.new(
      "guide.anchor", "足アンカー", Dashboard::GuideFigure::Anchor, ["両手の A ボタンを押し続けます"],
      captions: ["A を 2 秒", "矢印"], left: true, right: true, marker: true),
    Dashboard::GuideTab.new(
      "guide.height", "高さの保護", Dashboard::GuideFigure::Height, ["高さは自動で戻します"],
      captions: ["ずれた床", "元の高さへ戻す"]),
  ]
  with_settings.copy_with(guide: guide)
end

# 見出しの、設定のボタンの左にある、使い方を開くボタンの中心。
private def guide_button
  x, y = header_button
  {x - Dashboard::View::HEADER_BUTTON_W - Dashboard::View::HEADER_BUTTON_GAP, y}
end

describe "Dashboard の使い方のページ" do
  before_each { Runtime::I18n.locale = "ja" }
  after_each { Runtime::I18n.locale = Runtime::I18n::DEFAULT_LOCALE }

  it "使い方の中身が無ければ、使い方のボタンを出さない" do
    canvas = Dashboard::RecordingCanvas.new
    hits = view.render(canvas, with_settings)
    canvas.texts.should_not contain("使い方")
    hits.map(&.action).should_not contain(Dashboard::View::ACTION_OPEN_GUIDE)
  end

  it "使い方のボタンを押すと使い方のページへ移り、先頭のタブの文を出す" do
    rig = Rig.new(with_guide)
    rig.tick
    rig.click(*guide_button)
    rig.usecase.page.should eq(Dashboard::Page::Guide)

    canvas = Dashboard::RecordingCanvas.new
    hits = view.render(canvas, with_guide, Dashboard::Page::Guide)
    canvas.texts.should contain("両手の A ボタンを押し続けます")
    canvas.texts.should contain("A を 2 秒")
    canvas.texts.should contain("矢印")
    canvas.texts.should_not contain("高さは自動で戻します")
    canvas.texts.should_not contain("直近の記録")
    canvas.texts.should_not contain("保存")
    hits.map(&.action).should contain(Dashboard::View::ACTION_CLOSE_GUIDE)
  end

  it "設定のボタンは、使い方のボタンがあっても右端で押せる" do
    rig = Rig.new(with_guide)
    rig.tick
    rig.click(*header_button)
    rig.usecase.page.should eq(Dashboard::Page::Settings)
  end

  it "タブを押すと、そのタブの文を出す。設定のページで開いていたタブは変えない" do
    rig = Rig.new(with_guide)
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    rig.act("tab:anchor")
    rig.act(Dashboard::View::ACTION_CLOSE_SETTINGS)
    rig.act(Dashboard::View::ACTION_OPEN_GUIDE)
    rig.act("tab:guide.height")
    rig.usecase.guide_tab.should eq("guide.height")
    rig.usecase.tab.should eq("anchor")

    canvas = Dashboard::RecordingCanvas.new
    view.render(canvas, with_guide, Dashboard::Page::Guide, "guide.height")
    canvas.texts.should contain("高さは自動で戻します")
    canvas.texts.should contain("ずれた床")
    canvas.texts.should_not contain("両手の A ボタンを押し続けます")
  end

  it "タブは画面のタブの位置で押せる" do
    rig = Rig.new(with_guide)
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_GUIDE)
    rig.click(Dashboard::View::WIDTH * 0.75, Dashboard::View::TAB_TOP + Dashboard::View::TAB_H / 2)
    rig.usecase.guide_tab.should eq("guide.height")
  end

  it "幅に収まらない文は折り返して、すべて描く" do
    long = "あ" * 80
    page = Dashboard::GuideTab.new("guide.anchor", "足アンカー", Dashboard::GuideFigure::Anchor, [long])
    canvas = Dashboard::RecordingCanvas.new
    view.render(canvas, with_settings.copy_with(guide: [page]), Dashboard::Page::Guide)
    parts = canvas.texts.select(&.starts_with?("あ"))
    parts.size.should be > 1
    parts.join.should eq(long)
  end

  it "戻るを押すと状態のページへ戻る。設定の変更は頼まない" do
    rig = Rig.new(with_guide)
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_GUIDE)
    rig.click(*header_button)
    rig.usecase.page.should eq(Dashboard::Page::Status)
    rig.changed.should be_empty
    rig.pressed.should be_empty
  end

  it "タブを作り直したら、状態のページから始める" do
    rig = Rig.new(with_guide)
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_GUIDE)
    rig.act("tab:guide.height")
    rig.overlay.quit = true
    rig.tick(40.seconds)
    rig.overlay.quit = false
    rig.tick(80.seconds)
    rig.usecase.page.should eq(Dashboard::Page::Status)
    rig.usecase.guide_tab.should be_nil
  end
end

describe Dashboard::Icon do
  it "版の名前に -test が付くときだけ、色を入れ替える" do
    Dashboard::Icon.inverted?("0.1.0").should be_false
    Dashboard::Icon.inverted?("0.1.0-test3").should be_true
  end
end
