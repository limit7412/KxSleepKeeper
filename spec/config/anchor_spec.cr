require "../spec_helper"
require "../../src/input/models"

private def target
  Config::Usecase.new(Fakes::ConfigRepository.new)
end

private def messages(root : Config::Root) : Array(String)
  target.validate(root).map(&.message)
end

describe Config::Usecase do
  describe "#validate（足アンカー）" do
    it "既定では向きだけを固定し、睡眠モードに連動する" do
      anchor = Config::Root.default.anchor
      anchor.mode.should eq "direction"
      anchor.follow_sleep.should be_true
      anchor.tracking_system.should eq "standable"
    end

    it "direction と freeze の anchor.mode は通す" do
      %w[direction freeze].each do |mode|
        root = Config::Root.default
        root.anchor.mode = mode
        target.validate(root).should be_empty
      end
    end

    it "知らない anchor.mode は通さない" do
      root = Config::Root.default
      root.anchor.mode = "position"
      messages(root).any?(&.includes?("anchor.mode")).should be_true
    end

    it "空の anchor.tracking_system は通さない" do
      root = Config::Root.default
      root.anchor.tracking_system = " "
      messages(root).any?(&.includes?("anchor.tracking_system")).should be_true
    end

    it "矢印の秒数は 0 を通し、負の値と長すぎる値は通さない" do
      root = Config::Root.default
      root.anchor.marker_seconds = 0.0
      target.validate(root).should be_empty

      [-1.0, 61.0].each do |seconds|
        root.anchor.marker_seconds = seconds
        messages(root).any?(&.includes?("anchor.marker_seconds")).should be_true
      end
    end

    it "古い設定ファイルに無い項目は既定値で読む" do
      root = Config::Root.from_json(%({"log_level": "debug"}))
      root.anchor.mode.should eq "direction"
      root.input.long_press.hold_seconds.should eq 2.0
    end
  end

  describe "#validate（長押し）" do
    it "既定では両手の同時押しにする" do
      long_press = Config::Root.default.input.long_press
      long_press.hands.should eq "both"
      long_press.hold_seconds.should eq 2.0
    end

    it "知らないボタンと手は通さない" do
      root = Config::Root.default
      root.input.long_press.button = "b"
      messages(root).any?(&.includes?("input.long_press.button")).should be_true

      root = Config::Root.default
      root.input.long_press.hands = "any"
      messages(root).any?(&.includes?("input.long_press.hands")).should be_true
    end

    it "設定に書けるボタンは、どれも番号へ引ける" do
      Config::Usecase::INPUT_BUTTONS.each do |button|
        Input::BUTTONS.has_key?(button).should be_true
      end
      Config::Usecase::INPUT_HANDS.each do |hands|
        Input::Hands.parse?(hands).should_not be_nil
      end
    end

    it "短すぎる長押しは通さない" do
      root = Config::Root.default
      root.input.long_press.hold_seconds = 0.1
      messages(root).any?(&.includes?("input.long_press.hold_seconds")).should be_true
    end
  end
end
