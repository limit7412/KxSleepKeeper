require "../spec_helper"
require "../../src/dashboard/guide"
require "../../src/runtime/i18n"

private def guide
  Dashboard::Guide.new(->(key : String, vars : Hash(String, String)) { Runtime::I18n.t(key, vars) })
end

private def tab(root : Config::Root, key : String) : Dashboard::GuideTab
  guide.tabs(root).find! { |candidate| candidate.key == key }
end

private def anchor(root : Config::Root) : Dashboard::GuideTab
  tab(root, Dashboard::Guide::TAB_ANCHOR)
end

private def height(root : Config::Root) : Dashboard::GuideTab
  tab(root, Dashboard::Guide::TAB_HEIGHT)
end

describe Dashboard::Guide do
  before_each { Runtime::I18n.locale = "ja" }
  after_each { Runtime::I18n.locale = Runtime::I18n::DEFAULT_LOCALE }

  it "足アンカー、高さの保護の順にタブを並べ、それぞれの図を付ける" do
    tabs = guide.tabs(Config::Root.new)
    tabs.map(&.label).should eq(["足アンカー", "高さの保護"])
    tabs.map(&.figure).should eq([Dashboard::GuideFigure::Anchor, Dashboard::GuideFigure::Height])
  end

  it "既定の設定では、両手の A を 2 秒長押しする操作を、文と図の両方で案内する" do
    page = anchor(Config::Root.new)
    page.lines.first.should eq("両手の A を同時に 2 秒長押しで、固定と解除を切り替えます")
    page.captions.should eq(["A を 2 秒", "矢印"])
    page.left.should be_true
    page.right.should be_true
    page.marker.should be_true
  end

  it "長押しのボタン、手、秒数を変えたら、文も図もその設定に合わせる" do
    root = Config::Root.new
    root.input.long_press.button = "grip"
    root.input.long_press.hands = "left"
    root.input.long_press.hold_seconds = 3.5
    page = anchor(root)
    page.lines.first.should eq("左手の グリップ を 3.5 秒長押しで、固定と解除を切り替えます")
    page.captions.first.should eq("グリップ を 3.5 秒")
    page.left.should be_true
    page.right.should be_false
  end

  it "どちらかの手で押す設定では、図の両手を目立たせる" do
    root = Config::Root.new
    root.input.long_press.hands = "either"
    page = anchor(root)
    page.left.should be_true
    page.right.should be_true
  end

  it "長押しを切にしている間は、長押しを案内せず、図のコントローラーも目立たせない" do
    root = Config::Root.new
    root.input.long_press.enabled = false
    page = anchor(root)
    page.lines.any?(&.includes?("長押しで")).should be_false
    page.lines.should contain(Runtime::I18n.t("guide.anchor.hold_disabled"))
    page.captions.first.should be_empty
    page.left.should be_false
    page.right.should be_false
  end

  it "振動を切にしている間は、振動の回数を案内しない" do
    root = Config::Root.new
    root.input.long_press.haptics = false
    anchor(root).lines.should_not contain(Runtime::I18n.t("guide.anchor.haptics"))
  end

  it "矢印を出す秒数を案内し、0 秒なら文にも図にも矢印を出さない" do
    root = Config::Root.new
    root.anchor.marker_seconds = 8.0
    anchor(root).lines.should contain("固定すると、体の上に矢印が 8 秒出ます")

    root.anchor.marker_seconds = 0.0
    page = anchor(root)
    page.lines.any?(&.includes?("矢印")).should be_false
    page.marker.should be_false
    page.captions[1].should be_empty
  end

  it "睡眠モードに合わせた固定は、OyasumiVR 連携と追従の両方が有効なときだけ案内する" do
    root = Config::Root.new
    follow = Runtime::I18n.t("guide.anchor.follow_sleep")
    anchor(root).lines.should_not contain(follow)

    root.sleep.oyasumivr.enabled = true
    anchor(root).lines.should contain(follow)

    root.anchor.follow_sleep = false
    anchor(root).lines.should_not contain(follow)
  end

  it "横になっている間だけ働くことは、向きだけ固定の方式でだけ案内する。完全固定では、解除するまで止まることを案内する" do
    root = Config::Root.new
    lying = Runtime::I18n.t("guide.anchor.lying")
    freeze = Runtime::I18n.t("guide.anchor.freeze")
    anchor(root).lines.should contain(lying)
    anchor(root).lines.should_not contain(freeze)

    root.anchor.mode = "freeze"
    anchor(root).lines.should contain(freeze)
    anchor(root).lines.should_not contain(lying)
  end

  it "足の向きの固定を無効にしている間は、有効にする場所だけを案内し、図に操作を描かない" do
    root = Config::Root.new
    root.anchor.enabled = false
    page = anchor(root)
    page.lines.should eq([Runtime::I18n.t("guide.anchor.disabled")])
    page.left.should be_false
    page.right.should be_false
    page.marker.should be_false
  end

  it "高さの保護は、動かし方ごとに違う文で案内する" do
    root = Config::Root.new
    Config::Usecase::HEIGHT_MODES.each do |mode|
      root.height.mode = mode
      height(root).lines.first.should eq(Runtime::I18n.t("guide.height.mode.#{mode}"))
    end
  end

  it "自動で戻すのが睡眠モードの間だけであることは、自動で復元かつ OyasumiVR 連携のときだけ案内する" do
    root = Config::Root.new
    root.sleep.oyasumivr.enabled = true
    only = Runtime::I18n.t("guide.height.sleep_only")
    height(root).lines.should_not contain(only)

    root.height.mode = "restore"
    height(root).lines.should contain(only)
  end

  it "文は 1 つのタブに 5 つまでに収める" do
    root = Config::Root.new
    root.sleep.oyasumivr.enabled = true
    root.height.mode = "restore"
    guide.tabs(root).each { |page| page.lines.size.should be <= 5 }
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
        guide.tabs(root).each do |page|
          (page.lines + page.captions + [page.label]).each do |text|
            text.should_not start_with("guide.")
            text.should_not contain("{")
          end
        end
      end
    end
  end

  it "横になったら自動で固定する設定なら、その秒数を案内する" do
    root = Config::Root.new
    anchor(root).lines.none?(&.includes?("秒たつと自動で固定")).should be_true
    root.anchor.auto_lie = true
    root.anchor.lie_seconds = 10.0
    anchor(root).lines.should contain("横になって 10 秒たつと自動で固定し、体を起こすと解除します")
    # 完全固定では自動の固定が働かないので、案内しない。
    root.anchor.mode = "freeze"
    anchor(root).lines.none?(&.includes?("秒たつと自動で固定")).should be_true
  end
end
