require "../spec_helper"
require "../../src/dashboard/guide"
require "../../src/runtime/i18n"

private def guide
  Dashboard::Guide.new(->(key : String, vars : Hash(String, String)) { Runtime::I18n.t(key, vars) })
end

# タブの名前から、そのタブに並ぶ文を取り出す。
private def texts(root : Config::Root, tab : String) : Array(String)
  guide.tabs(root).find! { |candidate| candidate.key == tab }.settings.map(&.label)
end

describe Dashboard::Guide do
  before_each { Runtime::I18n.locale = "ja" }
  after_each { Runtime::I18n.locale = Runtime::I18n::DEFAULT_LOCALE }

  it "足アンカー、高さの保護、画面の見方の順にタブを並べる" do
    guide.tabs(Config::Root.new).map(&.label).should eq(["足アンカー", "高さの保護", "画面の見方"])
  end

  it "並べるのは見出しと説明の行だけで、押せる行は無い" do
    kinds = guide.tabs(Config::Root.new).flat_map(&.settings).map(&.kind).uniq
    kinds.sort.should eq([Dashboard::SettingKind::Heading, Dashboard::SettingKind::Note])
  end

  it "既定の設定では、両手の A ボタンを 2 秒押し続ける操作を案内する" do
    texts(Config::Root.new, Dashboard::Guide::TAB_ANCHOR)
      .should contain("両手のコントローラーの A ボタンを同時に 2 秒押し続けると、固定と解除が切り替わります")
  end

  it "長押しのボタン、手、秒数を変えたら、案内もその設定に合わせる" do
    root = Config::Root.new
    root.input.long_press.button = "grip"
    root.input.long_press.hands = "left"
    root.input.long_press.hold_seconds = 3.5
    texts(root, Dashboard::Guide::TAB_ANCHOR)
      .should contain("左手のコントローラーの グリップ ボタンを 3.5 秒押し続けると、固定と解除が切り替わります")
  end

  it "長押しを切にしている間は、長押しの操作を案内せず、入にする場所を案内する" do
    root = Config::Root.new
    root.input.long_press.enabled = false
    lines = texts(root, Dashboard::Guide::TAB_ANCHOR)
    lines.any?(&.includes?("押し続けると")).should be_false
    lines.should contain(Runtime::I18n.t("guide.anchor.hold_disabled"))
  end

  it "振動を切にしている間は、振動の回数を案内しない" do
    root = Config::Root.new
    root.input.long_press.haptics = false
    texts(root, Dashboard::Guide::TAB_ANCHOR).should_not contain(Runtime::I18n.t("guide.anchor.haptics"))
  end

  it "矢印を出す秒数を案内し、0 秒なら矢印を案内しない" do
    root = Config::Root.new
    root.anchor.marker_seconds = 8.0
    texts(root, Dashboard::Guide::TAB_ANCHOR).should contain("固定できると、足元に向きを示す矢印が 8 秒出ます")

    root.anchor.marker_seconds = 0.0
    texts(root, Dashboard::Guide::TAB_ANCHOR).any?(&.includes?("矢印")).should be_false
  end

  it "睡眠モードに合わせた固定は、OyasumiVR 連携と追従の両方が有効なときだけ案内する" do
    root = Config::Root.new
    follow = Runtime::I18n.t("guide.anchor.follow_sleep")
    texts(root, Dashboard::Guide::TAB_ANCHOR).should_not contain(follow)

    root.sleep.oyasumivr.enabled = true
    texts(root, Dashboard::Guide::TAB_ANCHOR).should contain(follow)

    root.anchor.follow_sleep = false
    texts(root, Dashboard::Guide::TAB_ANCHOR).should_not contain(follow)
  end

  it "足の向きの固定を無効にしている間は、有効にする場所だけを案内する" do
    root = Config::Root.new
    root.anchor.enabled = false
    texts(root, Dashboard::Guide::TAB_ANCHOR)
      .should eq([Runtime::I18n.t("guide.anchor.toggle"), Runtime::I18n.t("guide.anchor.disabled")])
  end

  it "高さの保護は、動かし方ごとに違う文で案内する" do
    root = Config::Root.new
    Config::Usecase::HEIGHT_MODES.each do |mode|
      root.height.mode = mode
      texts(root, Dashboard::Guide::TAB_HEIGHT).should contain(Runtime::I18n.t("guide.height.mode.#{mode}"))
    end
  end

  it "自動で戻すのが睡眠モードの間だけであることは、自動で復元かつ OyasumiVR 連携のときだけ案内する" do
    root = Config::Root.new
    root.sleep.oyasumivr.enabled = true
    only = Runtime::I18n.t("guide.height.sleep_only")
    texts(root, Dashboard::Guide::TAB_HEIGHT).should_not contain(only)

    root.height.mode = "restore"
    texts(root, Dashboard::Guide::TAB_HEIGHT).should contain(only)
  end

  it "英語でも、どの設定の組み合わせでも文言を引ける" do
    Runtime::I18n.locale = "en"
    Config::Usecase::INPUT_HANDS.each do |hands|
      Config::Usecase::INPUT_BUTTONS.each do |button|
        root = Config::Root.new
        root.input.long_press.hands = hands
        root.input.long_press.button = button
        root.sleep.oyasumivr.enabled = true
        root.height.mode = "restore"
        guide.tabs(root).flat_map(&.settings).each do |row|
          row.label.should_not start_with("guide.")
          row.label.should_not contain("{")
        end
      end
    end
  end
end
