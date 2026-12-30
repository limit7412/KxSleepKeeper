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

  it "足アンカーを無効にしている間は、区画もボタンも出さない" do
    shown = snapshot(nil)
    shown.sections.map(&.card.title).should eq(["高さの保護"])
    shown.sections.flat_map(&.buttons).map(&.action).should_not contain(Dashboard::Presenter::ACTION_ANCHOR)
  end

  it "足アンカーの区画を、高さの保護の区画の次に出す" do
    shown = snapshot(anchor)
    shown.sections.map(&.card.title).should eq(["高さの保護", "足アンカー"])
    shown.cards.map(&.title).should eq(["HMD のトラッキング", "睡眠モード"])
  end

  it "固定している間は、掛けている補正の角度を添える" do
    card = snapshot(anchor(anchored: true, correction: -12.4)).sections[1].card
    card.value.should eq "固定中"
    card.tone.should eq Dashboard::Tone::Ok
    card.detail.should eq "補正 -12°"
  end

  it "完全固定では、角度の代わりに方式を添える" do
    card = snapshot(anchor(anchored: true, mode: Anchor::Mode::Freeze)).sections[1].card
    card.detail.should eq "完全固定"
  end

  it "ドライバが応答しないことと、版が合わないことを出す" do
    missing = snapshot(anchor(link: Anchor::Link::Missing)).sections[1].card
    missing.value.should eq "ドライバなし"
    missing.tone.should eq Dashboard::Tone::Warn

    incompatible = snapshot(anchor(link: Anchor::Link::Incompatible)).sections[1].card
    incompatible.tone.should eq Dashboard::Tone::Ng
  end

  it "ボタンの文言を、固定しているかどうかで変える" do
    snapshot(anchor).sections[1].buttons.last.label.should eq "足の向きを固定"
    snapshot(anchor(anchored: true)).sections[1].buttons.last.label.should eq "足の固定を解除"
    snapshot(anchor).sections[1].buttons.last.action.should eq Dashboard::Presenter::ACTION_ANCHOR
  end

  it "固定と解除のボタンは、固定している間だけ塗って出す" do
    snapshot(anchor).sections[1].buttons.last.primary.should be_false
    snapshot(anchor(anchored: true)).sections[1].buttons.last.primary.should be_true
  end
end
