require "../spec_helper"
require "../../src/dashboard/presenter"
require "../../src/runtime/i18n"

private def snapshot(anchor : Dashboard::AnchorState?)
  translate = ->(key : String, vars : Hash(String, String)) { Runtime::I18n.t(key, vars) }
  state = Dashboard::State.new(
    phase: Height::Usecase::Phase::Tracking, mode: Height::Mode::Observe, lost_count: 0,
    remembered_height: nil, oyasumivr: OyasumiVR::Status::Disabled, notice: "",
    history: [] of Height::Record, anchor: anchor)
  Dashboard::Presenter.new(translate).snapshot(state)
end

private def anchor(link = Anchor::Link::Ready, anchored = false, mode = Anchor::Mode::Direction, correction = 0.0)
  Dashboard::AnchorState.new(link, anchored, mode, correction)
end

describe Dashboard::Presenter do
  before_each { Runtime::I18n.locale = "ja" }
  after_each { Runtime::I18n.locale = Runtime::I18n::DEFAULT_LOCALE }

  it "足アンカーを無効にしている間は、札もボタンも出さない" do
    shown = snapshot(nil)
    shown.cards.map(&.title).should_not contain("足アンカー")
    shown.buttons.map(&.action).should_not contain(Dashboard::Presenter::ACTION_ANCHOR)
  end

  it "足アンカーの札を、睡眠モードの札の前に出す" do
    snapshot(anchor).cards.map(&.title).should eq(["HMD のトラッキング", "高さの保護", "足アンカー", "睡眠モード"])
  end

  it "固定している間は、掛けている補正の角度を添える" do
    card = snapshot(anchor(anchored: true, correction: -12.4)).cards[2]
    card.value.should eq "固定中"
    card.tone.should eq Dashboard::Tone::Ok
    card.detail.should eq "補正 -12°"
  end

  it "完全固定では、角度の代わりに方式を添える" do
    card = snapshot(anchor(anchored: true, mode: Anchor::Mode::Freeze)).cards[2]
    card.detail.should eq "完全固定"
  end

  it "ドライバが応答しないことと、版が合わないことを出す" do
    missing = snapshot(anchor(link: Anchor::Link::Missing)).cards[2]
    missing.value.should eq "ドライバなし"
    missing.tone.should eq Dashboard::Tone::Warn

    incompatible = snapshot(anchor(link: Anchor::Link::Incompatible)).cards[2]
    incompatible.tone.should eq Dashboard::Tone::Ng
  end

  it "ボタンの文言を、固定しているかどうかで変える" do
    snapshot(anchor).buttons.last.label.should eq "足の向きを固定"
    snapshot(anchor(anchored: true)).buttons.last.label.should eq "足の向きの固定を解除"
    snapshot(anchor).buttons.last.action.should eq Dashboard::Presenter::ACTION_ANCHOR
  end
end
