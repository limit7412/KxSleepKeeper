require "../spec_helper"
require "../../src/dashboard/aim"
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

  it "上の札には、トラッキングと睡眠モードを出す" do
    cards = snapshot.cards
    cards.map(&.title).should eq(["HMD のトラッキング", "睡眠モード"])
    cards.map(&.value).should eq(["正常", "連携オフ"])
  end

  it "足アンカーを無効にしている間は、高さの保護の区画だけを出す" do
    sections = snapshot.sections
    sections.map(&.card.title).should eq(["高さの保護"])
    sections[0].card.value.should eq("記録のみ")
    sections[0].direction.should be_nil
  end

  it "トラッキングを失っている間は、注意の色でそう出す" do
    card = snapshot(phase: Height::Usecase::Phase::Lost, lost_count: 3).cards[0]
    card.value.should eq("ロスト中")
    card.tone.should eq(Dashboard::Tone::Warn)
    card.detail.should eq("ロスト 3 回")
  end

  it "記憶した高さがあれば、高さの保護の札に出す" do
    height_section(snapshot).card.detail.should eq("高さは未記憶")
    height_section(snapshot(remembered: 0.4321)).card.detail.should eq("記憶した高さ 0.43 m")
  end

  it "自動で復元する設定は、働いている色で出す" do
    card = height_section(snapshot(mode: Height::Mode::Restore)).card
    card.value.should eq("自動で復元")
    card.tone.should eq(Dashboard::Tone::Ok)
  end

  it "OyasumiVR を見つけていないことと、睡眠中であることを出す" do
    snapshot(oyasumivr: OyasumiVR::Status::NotFound).cards[1].tone.should eq(Dashboard::Tone::Warn)
    asleep = snapshot(oyasumivr: OyasumiVR::Status::Asleep).cards[1]
    asleep.value.should eq("睡眠中")
    asleep.tone.should eq(Dashboard::Tone::Ok)
  end

  it "高さの保護の区画に、自動で復元の切り替え、高さの記憶、復元、記憶の削除の順にボタンを出す" do
    height_section(snapshot).buttons.map(&.action).should eq([
      Dashboard::Presenter::ACTION_AUTO_RESTORE, Dashboard::Presenter::ACTION_REMEMBER,
      Dashboard::Presenter::ACTION_RESTORE, Dashboard::Presenter::ACTION_FORGET,
    ])
  end

  it "自動で復元のボタンは、入のときだけ塗って出す" do
    off = height_section(snapshot).buttons.first
    off.label.should eq("自動で復元：切")
    off.primary.should be_false

    on = height_section(snapshot(mode: Height::Mode::Restore)).buttons.first
    on.label.should eq("自動で復元：入")
    on.primary.should be_true

    height_section(snapshot(mode: Height::Mode::Off)).buttons.first.label.should eq("自動で復元：切")
  end

  it "記憶を削除するボタンは、記憶がある間だけ押せる" do
    height_section(snapshot).buttons[3].enabled.should be_false
    height_section(snapshot(remembered: 0.43)).buttons[3].enabled.should be_true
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
    cards = result.cards + result.sections.map(&.card)
    texts = cards.flat_map { |card| [card.title, card.value, card.detail] } +
            result.sections.flat_map(&.buttons).map(&.label) + result.rows.flat_map { |row| [row.label, row.text] }
    texts.each { |text| text.should_not match(/\A(dashboard|tray)\./) }
  end
end

describe Dashboard::View do
  before_each { Runtime::I18n.locale = "ja" }

  it "札、区画、記録を描き、ボタンの場所を返す" do
    canvas = Dashboard::RecordingCanvas.new
    hits = view.render(canvas, snapshot(notice: "03:04 高さを復元しました", history: [entry(Height::Outcome::Observed)]))
    canvas.texts.should contain("KxSleepKeeper")
    canvas.texts.should contain("HMD のトラッキング")
    canvas.texts.should contain("高さの保護")
    canvas.texts.should contain("03:04 高さを復元しました")
    canvas.texts.should contain("ずれを記録")
    # 記憶が無い間、記憶を削除するボタンは押せる場所に入れない。
    hits.map(&.action).should eq([
      Dashboard::Presenter::ACTION_AUTO_RESTORE, Dashboard::Presenter::ACTION_REMEMBER, Dashboard::Presenter::ACTION_RESTORE,
    ])
  end

  it "記憶があれば、記憶を削除するボタンも押せる" do
    hits = view.render(Dashboard::RecordingCanvas.new, snapshot(remembered: 0.43))
    hits.map(&.action).should contain(Dashboard::Presenter::ACTION_FORGET)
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
    rig.click(*button_at(rig.snapshot, Dashboard::Presenter::ACTION_AUTO_RESTORE))
    rig.pressed.should eq([Dashboard::Presenter::ACTION_AUTO_RESTORE])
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

# 高さの保護の区画。先頭に並ぶ。
private def height_section(shown : Dashboard::Snapshot) : Dashboard::Section
  shown.sections[0]
end

# 状態のページで、その行動を持つボタンの中心。
private def button_at(shown : Dashboard::Snapshot, action : String)
  hit = view.render(Dashboard::RecordingCanvas.new, shown).find! { |candidate| candidate.action == action }
  {hit.x + hit.w / 2, hit.y + hit.h / 2}
end

# 足の固定方向の帯と、向きを決める画面を持つ内容。
private def with_direction(
  saved : Float64? = 30.0, auto_lie = false, mode = Anchor::Mode::Direction, anchored = false,
  aim : Dashboard::AimState? = Dashboard::AimState.new(30.0, false, true, lying_body),
)
  base = state
  Dashboard::Presenter.new(translate).snapshot(base.copy_with(
    anchor: Dashboard::AnchorState.new(Anchor::Link::Ready, anchored, mode, 0.0, waiting: auto_lie && !anchored),
    direction: Dashboard::DirectionState.new(saved, auto_lie, mode),
    aim: aim,
  ))
end

# 頭を原点に、+Z の向きへ寝ている体。
private def lying_body(heading = 0.0)
  dx = Math.sin(heading)
  dz = Math.cos(heading)
  Anchor::Body.new(
    Anchor::Point.new(0.0, 0.5, 0.0),
    Anchor::Point.new(dx * 0.7, 0.45, dz * 0.7),
    Anchor::Point.new(dx * 1.6, 0.4, dz * 1.6),
  )
end

# 足アンカーの区画のボタンの段で、左から index 番目のボタンの中心。
private def foot_button(index : Int32)
  hits = view.render(Dashboard::RecordingCanvas.new, with_direction(aim: nil))
  anchor = hits.find! { |hit| hit.action == Dashboard::Presenter::ACTION_ANCHOR }
  {anchor.x + (anchor.w + Dashboard::View::BUTTON_GAP) * index + anchor.w / 2, anchor.y + anchor.h / 2}
end

describe Dashboard::Aim do
  it "コントローラーで指した向きを、1 度の刻みで受け取る" do
    aim = Dashboard::Aim.new(-> { 10.0.as(Float64?) }, -> { lying_body })
    aim.open
    aim.point(84.4)
    aim.degrees.should eq 84.0
    aim.dirty?.should be_true
    aim.point(-180.0)
    aim.degrees.should eq 180.0
    aim.point(Float64::NAN)
    aim.degrees.should eq 180.0
  end

  it "保存してある向きから始める" do
    aim = Dashboard::Aim.new(-> { 40.0.as(Float64?) }, -> { lying_body })
    aim.open
    aim.degrees.should eq 40.0
    aim.dirty?.should be_false
  end

  it "保存してある向きが無ければ、今の体の向きから始め、保存を促す" do
    aim = Dashboard::Aim.new(-> { nil.as(Float64?) }, -> { lying_body(Math::PI / 2) })
    aim.open
    aim.degrees.should eq 90.0
    aim.dirty?.should be_true
  end

  it "体の向きも読めなければ 0 から始める" do
    aim = Dashboard::Aim.new(-> { nil.as(Float64?) }, -> { Anchor::Body.new(nil, nil, nil) })
    aim.open
    aim.degrees.should eq 0.0
    aim.can_fit?.should be_false
    aim.fit.should be_false
  end

  it "5 度ずつ回し、180 度を越えたら反対側へ回り込む" do
    aim = Dashboard::Aim.new(-> { 175.0.as(Float64?) }, -> { lying_body })
    aim.open
    aim.turn(1)
    aim.degrees.should eq 180.0
    aim.turn(1)
    aim.degrees.should eq -175.0
    aim.turn(-1)
    aim.degrees.should eq 180.0
    aim.dirty?.should be_true
  end

  it "今の体の向きへ合わせ、元に戻せる" do
    aim = Dashboard::Aim.new(-> { 10.0.as(Float64?) }, -> { lying_body(-Math::PI / 4) })
    aim.open
    aim.fit.should be_true
    aim.degrees.should eq -45.0
    aim.reset
    aim.degrees.should eq 10.0
    aim.dirty?.should be_false
  end
end

describe "Dashboard の足の固定方向" do
  before_each { Runtime::I18n.locale = "ja" }
  after_each { Runtime::I18n.locale = Runtime::I18n::DEFAULT_LOCALE }

  it "足アンカーを無効にしている間は、帯を出さない" do
    snapshot.sections.any?(&.direction).should be_false
    canvas = Dashboard::RecordingCanvas.new
    hits = view.render(canvas, snapshot)
    canvas.texts.should_not contain("足の固定方向")
    hits.map(&.action).should_not contain(Dashboard::View::ACTION_OPEN_DIRECTION)
  end

  it "帯に、保存してある向きと、自動で固定の入と切を出す" do
    band = with_direction(saved: 30.0, auto_lie: true).sections[1].direction.not_nil!
    band.value.should eq "設定済み（+30°）"
    band.detail.should eq "横になるとこの向きで固定し、起きると解除します"
    band.auto_label.should eq "自動で固定：入"
    band.auto_on.should be_true

    band = with_direction(saved: nil, auto_lie: false).sections[1].direction.not_nil!
    band.value.should eq "未設定"
    band.auto_label.should eq "自動で固定：切"
    band.degrees.should be_nil
  end

  it "完全固定の間は、決めた向きを使わないことを出す" do
    band = with_direction(mode: Anchor::Mode::Freeze).sections[1].direction.not_nil!
    band.detail.should eq "固定の方式が「完全固定」の間は、固定方向も自動の固定も使いません"
  end

  it "自動で固定が入で、まだ固定していない間は、札に待機中と出す" do
    card = with_direction(auto_lie: true).sections[1].card
    card.value.should eq "待機中"
    card.detail.should eq "横になると固定"
    with_direction(auto_lie: true, anchored: true).sections[1].card.value.should eq "固定中"
  end

  it "足アンカーの区画は、高さの保護の区画の右に並べ、ボタンを 1 段に出す" do
    canvas = Dashboard::RecordingCanvas.new
    hits = view.render(canvas, with_direction)
    canvas.texts.should contain("足アンカー")
    canvas.texts.should contain("足の固定方向")
    height = hits.select { |hit| hit.action == Dashboard::Presenter::ACTION_REMEMBER || hit.action == Dashboard::Presenter::ACTION_RESTORE }
    foot = hits.select { |hit| hit.y >= Dashboard::View::SECTION_TOP && hit.x > height.max_of { |hit| hit.x + hit.w } }
    foot.map(&.action).should eq([
      Dashboard::Presenter::ACTION_ANCHOR, Dashboard::Presenter::ACTION_AUTO_LIE, Dashboard::View::ACTION_OPEN_DIRECTION,
    ])
    foot.map(&.y).uniq!.size.should eq 1
    # どの区画でも、ボタンは同じ幅になる。
    hits.select { |hit| hit.y >= Dashboard::View::SECTION_TOP }.map(&.w.round(3)).uniq!.size.should eq 1
    # 区画はどちらも同じ高さに収める。
    bottom = Dashboard::View::SECTION_TOP + Dashboard::View::SECTION_H
    hits.select { |hit| hit.y >= Dashboard::View::SECTION_TOP }.map { |hit| hit.y + hit.h }.max.should be_close(bottom, 1e-6)
  end

  it "帯を出しても、記録を 2 行は描く" do
    history = Array.new(5) { |index| entry(Height::Outcome::Observed, at: Time.local(2026, 1, 2, 3, index)) }
    shown = Dashboard::Presenter.new(translate).snapshot(state(history: history).copy_with(
      anchor: Dashboard::AnchorState.new(Anchor::Link::Ready, false, Anchor::Mode::Direction, 0.0),
      direction: Dashboard::DirectionState.new(nil, false, Anchor::Mode::Direction)))
    canvas = Dashboard::RecordingCanvas.new
    view.render(canvas, shown)
    canvas.texts.count("ずれを記録").should eq 2
  end

  it "自動で固定のボタンを押すと、切り替えを伝える" do
    rig = Rig.new(with_direction)
    rig.tick
    rig.click(*foot_button(1))
    rig.pressed.should eq([Dashboard::Presenter::ACTION_AUTO_LIE])
    rig.usecase.page.should eq(Dashboard::Page::Status)
  end

  it "固定方向を設定のボタンを押すと、向きを決める画面へ移り、開いたことを伝える" do
    rig = Rig.new(with_direction)
    rig.tick
    rig.usecase.aiming?.should be_false
    rig.click(*foot_button(2))
    rig.usecase.page.should eq(Dashboard::Page::Direction)
    rig.usecase.aiming?.should be_true
    rig.pressed.should eq([Dashboard::View::ACTION_OPEN_DIRECTION])
  end

  it "向きを決める画面の内容が無ければ、開くボタンを押せない" do
    rig = Rig.new(with_direction(aim: nil))
    rig.tick
    rig.click(*foot_button(2))
    rig.usecase.page.should eq(Dashboard::Page::Status)
    rig.pressed.should be_empty
  end

  it "向きを決める画面に、向きの値と操作のボタンを出す" do
    shown = with_direction(aim: Dashboard::AimState.new(-45.0, true, true, lying_body))
    canvas = Dashboard::RecordingCanvas.new
    hits = view.render(canvas, shown, Dashboard::Page::Direction)
    canvas.texts.should contain("足の固定方向を設定")
    canvas.texts.should contain("-45°")
    canvas.texts.should contain("まだ保存していません")
    canvas.texts.should_not contain("直近の記録")
    canvas.texts.should contain("コントローラーで向ける")
    hits.map(&.action).should eq([
      Dashboard::View::ACTION_CLOSE_DIRECTION,
      Dashboard::Presenter::ACTION_AIM_STEER,
      Dashboard::Presenter::ACTION_AIM_FIT,
      Dashboard::Presenter::ACTION_AIM_LEFT, Dashboard::Presenter::ACTION_AIM_RIGHT,
      Dashboard::Presenter::ACTION_AIM_RESET, Dashboard::Presenter::ACTION_AIM_SAVE,
    ])
  end

  it "コントローラーで向きを決めている間は、やめるボタンと、ダッシュボードを閉じる案内を出す" do
    shown = with_direction(aim: Dashboard::AimState.new(-45.0, true, true, lying_body, steering: true))
    canvas = Dashboard::RecordingCanvas.new
    view.render(canvas, shown, Dashboard::Page::Direction)
    canvas.texts.should contain("コントローラーで向けるのをやめる")
    canvas.texts.should contain("ダッシュボードを閉じて向けてください")
    canvas.texts.should_not contain("まだ保存していません")
  end

  it "変えていない間は、元に戻すと保存を押せない。体の向きを読めない間は、合わせるボタンを押せない" do
    shown = with_direction(aim: Dashboard::AimState.new(30.0, false, false, Anchor::Body.new(nil, nil, nil)))
    canvas = Dashboard::RecordingCanvas.new
    hits = view.render(canvas, shown, Dashboard::Page::Direction)
    canvas.texts.should contain("腰と足の位置を読めていません")
    hits.map(&.action).should eq([
      Dashboard::View::ACTION_CLOSE_DIRECTION,
      Dashboard::Presenter::ACTION_AIM_STEER,
      Dashboard::Presenter::ACTION_AIM_LEFT, Dashboard::Presenter::ACTION_AIM_RIGHT,
    ])
  end

  it "保存を押すと、保存を伝えて状態のページへ戻る" do
    rig = Rig.new(with_direction(aim: Dashboard::AimState.new(35.0, true, true, lying_body)))
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_DIRECTION)
    rig.act(Dashboard::Presenter::ACTION_AIM_LEFT)
    rig.act(Dashboard::Presenter::ACTION_AIM_SAVE)
    rig.pressed.should eq([
      Dashboard::View::ACTION_OPEN_DIRECTION, Dashboard::Presenter::ACTION_AIM_LEFT, Dashboard::Presenter::ACTION_AIM_SAVE,
    ])
    rig.usecase.page.should eq(Dashboard::Page::Status)
  end

  it "戻るを押すと、閉じたことを伝えて状態のページへ戻る" do
    rig = Rig.new(with_direction)
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_DIRECTION)
    rig.click(*header_button)
    rig.usecase.page.should eq(Dashboard::Page::Status)
    rig.usecase.aiming?.should be_false
    rig.pressed.should eq([Dashboard::View::ACTION_OPEN_DIRECTION, Dashboard::View::ACTION_CLOSE_DIRECTION])
  end

  it "向きの矢印は、0 度で下、90 度で右を指す" do
    Dashboard::View.aim_vector(0.0).should eq({0.0, 1.0})
    x, y = Dashboard::View.aim_vector(90.0)
    x.should be_close(1.0, 1e-9)
    y.should be_close(0.0, 1e-9)
  end

  it "英語でも、帯と画面の文言を引ける" do
    Runtime::I18n.locale = "en"
    shown = with_direction(auto_lie: true)
    shown.sections[1].direction.not_nil!.auto_label.should eq "Auto anchor: On"
    canvas = Dashboard::RecordingCanvas.new
    view.render(canvas, shown, Dashboard::Page::Direction)
    canvas.texts.none?(&.starts_with?("dashboard.")).should be_true
  end
end

describe Dashboard::Icon do
  it "版の名前に -test が付くときだけ、色を入れ替える" do
    Dashboard::Icon.inverted?("0.1.0").should be_false
    Dashboard::Icon.inverted?("0.1.0-test3").should be_true
  end
end

private def driver_status(
  registration = Driver::Registration::None, path : String? = nil, bundled = true, steamvr_found = true,
  restart_pending = false,
)
  Driver::Status.new(registration, path, bundled, steamvr_found, restart_pending)
end

private def with_driver(
  status = driver_status, link = Anchor::Link::Unknown, steamvr = true, notice = "",
  anchor : Dashboard::AnchorState? = nil,
)
  Dashboard::Presenter.new(translate).snapshot(state.copy_with(
    anchor: anchor, driver: Dashboard::DriverState.new(status, link, steamvr, "1.2.3", notice)))
end

describe "Dashboard のドライバのページ" do
  before_each { Runtime::I18n.locale = "ja" }
  after_each { Runtime::I18n.locale = Runtime::I18n::DEFAULT_LOCALE }

  it "ドライバの様子を読めなければ、開くボタンを出さない" do
    snapshot.driver.should be_nil
    hits = view.render(Dashboard::RecordingCanvas.new, snapshot)
    hits.map(&.action).should_not contain(Dashboard::View::ACTION_OPEN_DRIVER)
  end

  it "未導入なら、導入のボタンだけを押せる" do
    panel = with_driver.driver.not_nil!
    panel.value.should eq "未導入"
    panel.install_label.should eq "ドライバを導入"
    panel.can_install.should be_true
    panel.can_remove.should be_false
    panel.lines.should eq ["本体の版: 1.2.3"]
  end

  it "導入した直後は、SteamVR の再起動を待っていると出す" do
    status = driver_status(Driver::Registration::Current, "C:\\Tools\\drivers\\1.2.3\\kxsleepkeeper", restart_pending: true)
    panel = with_driver(status, Anchor::Link::Missing).driver.not_nil!
    panel.value.should eq "再起動待ち"
    panel.detail.should eq "SteamVR を再起動すると有効になります"
    panel.install_label.should eq "導入済み"
    panel.can_install.should be_false
    panel.can_remove.should be_true
    panel.lines.should contain("登録先: C:\\Tools\\drivers\\1.2.3\\kxsleepkeeper")
  end

  it "登録してあって、SteamVR が動いていなければ、導入済みと出す" do
    status = driver_status(Driver::Registration::Current)
    with_driver(status, Anchor::Link::Missing, steamvr: false).driver.not_nil!.value.should eq "導入済み"
    # 足の向きの固定を無効にしている間は、動いているかを確かめていない。
    with_driver(status, Anchor::Link::Unknown).driver.not_nil!.value.should eq "導入済み"
  end

  it "同じ版が動いていれば、動作中と出す" do
    panel = with_driver(driver_status(Driver::Registration::Current), Anchor::Link::Ready).driver.not_nil!
    panel.value.should eq "動作中"
    panel.tone.should eq Dashboard::Tone::Ok
    panel.detail.should eq "本体と同じ版のドライバが動いています"
  end

  it "付け替えたあとも前の版が使えていれば、動作中のまま、切り替わる時期を添える" do
    status = driver_status(Driver::Registration::Current, restart_pending: true)
    panel = with_driver(status, Anchor::Link::Ready).driver.not_nil!
    panel.value.should eq "動作中"
    panel.detail.should contain("次の SteamVR の起動から切り替わります")
  end

  it "付け替えたあと、動いている版が合わなければ、再起動待ちと出す" do
    status = driver_status(Driver::Registration::Current, restart_pending: true)
    with_driver(status, Anchor::Link::Incompatible).driver.not_nil!.value.should eq "再起動待ち"
  end

  it "別の版か、手で登録したものがあれば、更新のボタンを出す" do
    stale = with_driver(driver_status(Driver::Registration::Stale), Anchor::Link::Ready).driver.not_nil!
    stale.value.should eq "更新が必要"
    stale.install_label.should eq "ドライバを更新"
    stale.can_install.should be_true

    external = with_driver(driver_status(Driver::Registration::External), Anchor::Link::Incompatible).driver.not_nil!
    external.value.should eq "版の不一致"
    external.tone.should eq Dashboard::Tone::Ng
    external.install_label.should eq "ドライバを更新"
    external.can_remove.should be_true
  end

  it "取り外したあと、SteamVR を起動し直すまでは、そのことを出す" do
    panel = with_driver(driver_status(restart_pending: true), Anchor::Link::Ready).driver.not_nil!
    panel.value.should eq "取り外し済み"
    panel.can_install.should be_true
  end

  it "ドライバを持たない本体と、SteamVR が見つからない間は、導入を押せなくして理由を出す" do
    panel = with_driver(driver_status(bundled: false)).driver.not_nil!
    panel.can_install.should be_false
    panel.detail.should eq "この本体にはドライバが入っていないため、導入できません"

    panel = with_driver(driver_status(Driver::Registration::Current, steamvr_found: false)).driver.not_nil!
    panel.can_install.should be_false
    panel.can_remove.should be_false
    panel.detail.should eq "SteamVR の設定が見つからないため、登録を変えられません"
  end

  it "足アンカーの札に、次に行うことを添える" do
    missing = Dashboard::AnchorState.new(Anchor::Link::Missing, false, Anchor::Mode::Direction, 0.0)
    card = with_driver(anchor: missing).sections[1].card
    card.value.should eq "ドライバなし"
    card.detail.should eq "「ドライバ」から導入できます"

    card = with_driver(driver_status(Driver::Registration::Current), anchor: missing).sections[1].card
    card.value.should eq "再起動待ち"

    incompatible = Dashboard::AnchorState.new(Anchor::Link::Incompatible, false, Anchor::Mode::Direction, 0.0)
    card = with_driver(driver_status(Driver::Registration::External), anchor: incompatible).sections[1].card
    card.value.should eq "版の不一致"
    card.detail.should eq "「ドライバ」から更新できます"
    with_driver(driver_status(Driver::Registration::Current), anchor: incompatible).sections[1].card.value.should eq "再起動待ち"
  end

  it "ドライバのボタンを押すとページへ移り、状態、注記、ボタンを出す" do
    rig = Rig.new(with_driver(notice: "03:04 ドライバを導入しました"))
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_DRIVER)
    rig.usecase.page.should eq(Dashboard::Page::Driver)
    rig.pressed.should be_empty

    canvas = Dashboard::RecordingCanvas.new
    hits = view.render(canvas, rig.snapshot, Dashboard::Page::Driver)
    canvas.texts.should contain("足アンカーのドライバ")
    canvas.texts.should contain("未導入")
    canvas.texts.should contain("03:04 ドライバを導入しました")
    canvas.texts.should_not contain("直近の記録")
    # 押せないボタンは、押せる場所へ入れない。
    hits.map(&.action).should eq([Dashboard::View::ACTION_CLOSE_DRIVER, Dashboard::Presenter::ACTION_DRIVER_INSTALL])
  end

  it "ドライバのボタンは、使い方と設定のボタンの左に並ぶ" do
    shown = with_driver.copy_with(settings: with_settings.settings, guide: with_guide.guide)
    hits = view.render(Dashboard::RecordingCanvas.new, shown)
    opens = hits.select(&.action.ends_with?(".open")).sort_by!(&.x).map(&.action)
    opens.should eq([
      Dashboard::View::ACTION_OPEN_DRIVER, Dashboard::View::ACTION_OPEN_GUIDE, Dashboard::View::ACTION_OPEN_SETTINGS,
    ])
  end

  it "導入を押すと、その操作を伝える" do
    rig = Rig.new(with_driver)
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_DRIVER)
    rig.act(Dashboard::Presenter::ACTION_DRIVER_INSTALL)
    rig.pressed.should eq([Dashboard::Presenter::ACTION_DRIVER_INSTALL])
  end

  it "取り外しは、2 回押すまで行わない。1 回目はボタンの字を替える" do
    shown = with_driver(driver_status(Driver::Registration::Current), Anchor::Link::Ready)
    rig = Rig.new(shown)
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_DRIVER)

    rig.act(Dashboard::Presenter::ACTION_DRIVER_REMOVE)
    rig.pressed.should be_empty
    canvas = Dashboard::RecordingCanvas.new
    view.render(canvas, shown, Dashboard::Page::Driver, confirm: true)
    canvas.texts.should contain("もう一度押すと取り外します")
    canvas.texts.should_not contain("取り外す")

    rig.act(Dashboard::Presenter::ACTION_DRIVER_REMOVE)
    rig.pressed.should eq([Dashboard::Presenter::ACTION_DRIVER_REMOVE])
  end

  it "取り外しのあとに別の操作を挟んだら、もう一度確かめるところから始める" do
    rig = Rig.new(with_driver(driver_status(Driver::Registration::Current), Anchor::Link::Ready))
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_DRIVER)
    rig.act(Dashboard::Presenter::ACTION_DRIVER_REMOVE)
    rig.act(Dashboard::View::ACTION_CLOSE_DRIVER)
    rig.act(Dashboard::View::ACTION_OPEN_DRIVER)
    rig.act(Dashboard::Presenter::ACTION_DRIVER_REMOVE)
    rig.pressed.should be_empty
  end

  it "取り外しを 1 回押したら、描き直す" do
    rig = Rig.new(with_driver(driver_status(Driver::Registration::Current), Anchor::Link::Ready))
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_DRIVER)
    frames = rig.overlay.frames
    rig.act(Dashboard::Presenter::ACTION_DRIVER_REMOVE)
    rig.overlay.frames.should eq(frames + 1)
  end

  it "英語でも、どの文言も引ける" do
    Runtime::I18n.locale = "en"
    Driver::Registration.each do |registration|
      Anchor::Link.each do |link|
        [true, false].each do |pending|
          panel = with_driver(driver_status(registration, restart_pending: pending), link).driver.not_nil!
          [panel.value, panel.detail, panel.install_label, panel.remove_label].each do |text|
            text.should_not start_with("dashboard.")
          end
        end
      end
    end
  end
end

private def with_update(
  phase = Dashboard::UpdatePhase::UpToDate, tag : String? = nil, channel = "stable", auto_check = true,
  checked_at : Time? = nil, notice = "",
)
  Dashboard::Presenter.new(translate).snapshot(state.copy_with(
    update: Dashboard::UpdateState.new(phase, "1.2.3", channel, tag, auto_check, checked_at, notice)))
end

describe "Dashboard の更新のページ" do
  before_each { Runtime::I18n.locale = "ja" }
  after_each { Runtime::I18n.locale = Runtime::I18n::DEFAULT_LOCALE }

  it "更新の様子を渡されなければ、開くボタンを出さない" do
    snapshot.update.should be_nil
    hits = view.render(Dashboard::RecordingCanvas.new, snapshot)
    hits.map(&.action).should_not contain(Dashboard::View::ACTION_OPEN_UPDATE)
  end

  it "最新なら、確認だけを押せる" do
    panel = with_update(checked_at: Time.local(2026, 12, 28, 3, 4)).update.not_nil!
    panel.value.should eq "最新です"
    panel.tone.should eq Dashboard::Tone::Ok
    panel.check_label.should eq "更新を確認"
    panel.can_check.should be_true
    panel.next_label.should eq "ダウンロード"
    panel.can_next.should be_false
    panel.attention.should be_false
    panel.lines.should eq [
      "実行中: 1.2.3", "チャンネル: 安定版", "自動の確認: 入（起動時と 24 時間ごと）", "最後の確認: 12-28 03:04",
    ]
  end

  it "自動の確認を切っていて、まだ確認していなければ、そのことを出す" do
    panel = with_update(Dashboard::UpdatePhase::Unchecked, channel: "test", auto_check: false).update.not_nil!
    panel.value.should eq "未確認"
    panel.can_check.should be_true
    panel.lines.should eq ["実行中: 1.2.3", "チャンネル: テスト版", "自動の確認: 切", "最後の確認: まだ"]
  end

  it "確認している間は、確認を押せなくする" do
    panel = with_update(Dashboard::UpdatePhase::Checking).update.not_nil!
    panel.value.should eq "確認中…"
    panel.check_label.should eq "確認中…"
    panel.can_check.should be_false
    panel.can_next.should be_false
  end

  it "新しい版があれば、ダウンロードを押せて、開くボタンを目立たせる" do
    panel = with_update(Dashboard::UpdatePhase::Available, "1.3.0").update.not_nil!
    panel.value.should eq "1.3.0 があります"
    panel.next_action.should eq Dashboard::Presenter::ACTION_UPDATE_DOWNLOAD
    panel.can_next.should be_true
    panel.restarts.should be_false
    panel.attention.should be_true
  end

  it "実行ファイルが添付されていない版は、ダウンロードを押せなくして進む先を出す" do
    panel = with_update(Dashboard::UpdatePhase::NoAsset, "1.3.0").update.not_nil!
    panel.value.should eq "1.3.0 があります"
    panel.tone.should eq Dashboard::Tone::Warn
    panel.detail.should contain("リリースページ")
    panel.can_next.should be_false
    panel.attention.should be_false
  end

  it "ダウンロードしている間は、確認もダウンロードも押せなくする" do
    panel = with_update(Dashboard::UpdatePhase::Downloading, "1.3.0").update.not_nil!
    panel.value.should eq "1.3.0 を取得中…"
    panel.next_label.should eq "ダウンロード中…"
    panel.can_check.should be_false
    panel.can_next.should be_false
  end

  it "ダウンロードが済んだら、右のボタンを適用に替える" do
    panel = with_update(Dashboard::UpdatePhase::Staged, "1.3.0").update.not_nil!
    panel.value.should eq "1.3.0 を適用できます"
    panel.next_label.should eq "適用して再起動"
    panel.next_action.should eq Dashboard::Presenter::ACTION_UPDATE_APPLY
    panel.can_next.should be_true
    panel.restarts.should be_true
    panel.attention.should be_true
    # 別のチャンネルを確かめ直せるよう、確認は押せるままにする。
    panel.can_check.should be_true
  end

  it "確認できなかったときは、理由を出して、確認を押し直せるようにする" do
    panel = with_update(Dashboard::UpdatePhase::Unreachable).update.not_nil!
    panel.value.should eq "確認できませんでした"
    panel.tone.should eq Dashboard::Tone::Warn
    panel.detail.should contain("ネットワーク")
    panel.can_check.should be_true

    with_update(Dashboard::UpdatePhase::Incomplete).update.not_nil!.detail.should contain("リリースページ")
  end

  it "実行ファイルが元の場所に無い間は、どのボタンも押せなくする" do
    panel = with_update(Dashboard::UpdatePhase::Broken).update.not_nil!
    panel.value.should eq "復旧が必要です"
    panel.tone.should eq Dashboard::Tone::Ng
    panel.can_check.should be_false
    panel.can_next.should be_false
  end

  it "更新のボタンを押すとページへ移り、状態、注記、ボタンを出す" do
    rig = Rig.new(with_update(Dashboard::UpdatePhase::Available, "1.3.0", notice: "03:04 更新をダウンロードできませんでした"))
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_UPDATE)
    rig.usecase.page.should eq(Dashboard::Page::Update)
    rig.pressed.should be_empty

    canvas = Dashboard::RecordingCanvas.new
    hits = view.render(canvas, rig.snapshot, Dashboard::Page::Update)
    canvas.texts.should contain("本体の更新")
    canvas.texts.should contain("1.3.0 があります")
    canvas.texts.should contain("実行中: 1.2.3")
    canvas.texts.should contain("03:04 更新をダウンロードできませんでした")
    canvas.texts.should_not contain("直近の記録")
    hits.map(&.action).should eq([
      Dashboard::View::ACTION_CLOSE_UPDATE, Dashboard::Presenter::ACTION_UPDATE_CHECK,
      Dashboard::Presenter::ACTION_UPDATE_DOWNLOAD,
    ])

    rig.act(Dashboard::View::ACTION_CLOSE_UPDATE)
    rig.usecase.page.should eq(Dashboard::Page::Status)
  end

  it "押せないボタンは、押せる場所へ入れない" do
    hits = view.render(Dashboard::RecordingCanvas.new, with_update(Dashboard::UpdatePhase::Checking), Dashboard::Page::Update)
    hits.map(&.action).should eq([Dashboard::View::ACTION_CLOSE_UPDATE])
  end

  it "更新のボタンは、ドライバ、使い方、設定のボタンの左に並ぶ" do
    shown = with_update.copy_with(settings: with_settings.settings, guide: with_guide.guide, driver: with_driver.driver)
    hits = view.render(Dashboard::RecordingCanvas.new, shown)
    opens = hits.select(&.action.ends_with?(".open")).sort_by!(&.x).map(&.action)
    opens.should eq([
      Dashboard::View::ACTION_OPEN_UPDATE, Dashboard::View::ACTION_OPEN_DRIVER,
      Dashboard::View::ACTION_OPEN_GUIDE, Dashboard::View::ACTION_OPEN_SETTINGS,
    ])
    hits.all? { |hit| hit.x >= Dashboard::View::MARGIN }.should be_true
  end

  it "確認とダウンロードは、押すとその操作を伝える" do
    rig = Rig.new(with_update(Dashboard::UpdatePhase::Available, "1.3.0"))
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_UPDATE)
    rig.act(Dashboard::Presenter::ACTION_UPDATE_CHECK)
    rig.act(Dashboard::Presenter::ACTION_UPDATE_DOWNLOAD)
    rig.pressed.should eq([Dashboard::Presenter::ACTION_UPDATE_CHECK, Dashboard::Presenter::ACTION_UPDATE_DOWNLOAD])
  end

  it "適用は、2 回押すまで行わない。1 回目はボタンの字を替える" do
    shown = with_update(Dashboard::UpdatePhase::Staged, "1.3.0")
    rig = Rig.new(shown)
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_UPDATE)

    frames = rig.overlay.frames
    rig.act(Dashboard::Presenter::ACTION_UPDATE_APPLY)
    rig.pressed.should be_empty
    rig.overlay.frames.should eq(frames + 1)
    canvas = Dashboard::RecordingCanvas.new
    view.render(canvas, shown, Dashboard::Page::Update, confirm: true)
    canvas.texts.should contain("もう一度押すと再起動します")
    canvas.texts.should_not contain("適用して再起動")

    rig.act(Dashboard::Presenter::ACTION_UPDATE_APPLY)
    rig.pressed.should eq([Dashboard::Presenter::ACTION_UPDATE_APPLY])
  end

  it "適用のあとに別の操作を挟んだら、もう一度確かめるところから始める" do
    rig = Rig.new(with_update(Dashboard::UpdatePhase::Staged, "1.3.0"))
    rig.tick
    rig.act(Dashboard::View::ACTION_OPEN_UPDATE)
    rig.act(Dashboard::Presenter::ACTION_UPDATE_APPLY)
    rig.act(Dashboard::Presenter::ACTION_UPDATE_CHECK)
    rig.act(Dashboard::Presenter::ACTION_UPDATE_APPLY)
    rig.pressed.should eq([Dashboard::Presenter::ACTION_UPDATE_CHECK])
  end

  it "英語でも、どの文言も引ける" do
    Runtime::I18n.locale = "en"
    Dashboard::UpdatePhase.each do |phase|
      %w[stable test].each do |channel|
        panel = with_update(phase, "1.3.0", channel).update.not_nil!
        texts = [panel.value, panel.detail, panel.check_label, panel.next_label] + panel.lines + panel.notes
        texts.each { |text| text.should_not start_with("dashboard.") }
        panel.lines[1].should_not contain("settings.")
      end
    end
  end
end
