require "../spec_helper"
# 描いた文字を記録する Canvas（Dashboard::RecordingCanvas）を借りる。
require "./dashboard_spec"
require "../../src/config/usecase"
require "../../src/dashboard/settings"
require "../../src/dashboard/view"
require "../../src/runtime/i18n"

private def form_translate
  ->(key : String, vars : Hash(String, String)) { Runtime::I18n.t(key, vars) }
end

# 設定と、それを編集する画面の中身を組み立てる。
private def settings_form(stored : String? = nil, hooks = Dashboard::Settings::Hooks.new)
  repository = Fakes::ConfigRepository.new(stored || Config::Root.default.to_json)
  config = Config::Usecase.new(repository)
  config.load.should be_empty
  {Dashboard::Settings.new(config, form_translate, "0.1.0", hooks), config, repository}
end

private def row(form : Dashboard::Settings, key : String) : Dashboard::Setting
  form.tabs.flat_map(&.settings).find { |setting| setting.key == key } || raise "行が無い: #{key}"
end

# 画面を作り直してから押す。押せる行は、直前に作った画面のものに限る。
private def press(form : Dashboard::Settings, key : String, direction : Int32 = 0) : Nil
  form.tabs
  form.press(key, direction)
end

private def type(form : Dashboard::Settings, key : String, text : String) : Nil
  form.tabs
  form.input(key, text)
end

private def settings_snapshot(form : Dashboard::Settings) : Dashboard::Snapshot
  Dashboard::Snapshot.new(
    note: "", cards: [] of Dashboard::Card, sections: [] of Dashboard::Section, notice: "",
    rows: [] of Dashboard::Row, settings: form.tabs, settings_bar: form.bar)
end

describe Dashboard::Settings do
  before_each { Runtime::I18n.locale = "ja" }
  after_each { Runtime::I18n.locale = Runtime::I18n::DEFAULT_LOCALE }

  it "機能ごとのタブを並べる" do
    form, _, _ = settings_form
    form.tabs.map(&.label).should eq ["高さの保護", "足アンカー", "操作", "睡眠モード", "通知", "全般"]
  end

  it "設定ファイルの、利用者が編集する項目をすべて並べる" do
    form, _, _ = settings_form
    form.tabs.flat_map(&.settings).map(&.key).reject(&.empty?).should eq [
      "height.mode", "height.settle_seconds", "height.min_correction_m", "height.max_correction_m",
      "anchor.enabled", "anchor.mode", "anchor.follow_sleep", "anchor.auto_lie", "anchor.lie_seconds",
      "anchor.marker_seconds", "anchor.tracking_system",
      "input.long_press.enabled", "input.long_press.button", "input.long_press.hands",
      "input.long_press.hold_seconds", "input.long_press.haptics",
      "sleep.oyasumivr.enabled", "sleep.oyasumivr.poll_interval_s",
      "xsoverlay.enabled", "xsoverlay.port",
      "language", "log_level", "update.check_enabled", "update.channel", "dashboard.enabled",
    ]
  end

  it "いまの設定を、選んだ言語の文言で出す" do
    form, _, _ = settings_form
    row(form, "height.mode").value.should eq "記録のみ"
    row(form, "height.settle_seconds").value.should eq "5.0"
    row(form, "height.min_correction_m").value.should eq "0.05"
    row(form, "input.long_press.hands").value.should eq "両手を同時に"
    row(form, "anchor.enabled").on.should be_true
    row(form, "xsoverlay.port").value.should eq "42070"
  end

  it "開いた直後は、保存していない変更が無い" do
    form, _, repository = settings_form
    form.dirty?.should be_false
    form.bar.dirty.should be_false
    repository.save_count.should eq 0
  end

  it "手で書いた細かい値は、画面で動かさない限り変えない" do
    stored = Config::Root.default
    stored.height.min_correction_m = 0.125
    form, config, _ = settings_form(stored.to_json)
    form.dirty?.should be_false

    press(form, "height.mode", 1)
    form.press(Dashboard::SETTINGS_SAVE, 0)
    config.current.height.mode.should eq "restore"
    config.current.height.min_correction_m.should eq 0.125
  end

  it "手で書いた細かい値の欄へ、丸めると同じになる値を打ったら、打った値を保存する" do
    stored = Config::Root.default
    stored.height.min_correction_m = 0.125
    form, config, _ = settings_form(stored.to_json)
    row(form, "height.min_correction_m").value.should eq "0.12"

    type(form, "height.min_correction_m", "0.12")
    form.dirty?.should be_true
    press(form, Dashboard::SETTINGS_SAVE)
    config.current.height.min_correction_m.should eq 0.12
    form.dirty?.should be_false
  end

  it "打った小数は、画面に出す桁へ丸めて持つ" do
    form, config, _ = settings_form
    type(form, "input.long_press.hold_seconds", "2.34")
    row(form, "input.long_press.hold_seconds").value.should eq "2.3"
    press(form, Dashboard::SETTINGS_SAVE)
    config.current.input.long_press.hold_seconds.should eq 2.3
  end

  it "表示より細かい値を左右のボタンで動かしたら、見えている値から動かす" do
    stored = Config::Root.default
    stored.input.long_press.hold_seconds = 2.34
    form, config, _ = settings_form(stored.to_json)
    row(form, "input.long_press.hold_seconds").value.should eq "2.3"
    form.dirty?.should be_false

    press(form, "input.long_press.hold_seconds", 1)
    row(form, "input.long_press.hold_seconds").value.should eq "2.8"
    press(form, Dashboard::SETTINGS_SAVE)
    config.current.input.long_press.hold_seconds.should eq 2.8
  end

  it "押した値は下書きへ入るだけで、保存を押したときに書いて反映する" do
    form, config, repository = settings_form
    applied = [] of Config::Root
    config.on_apply = ->(root : Config::Root) { applied << root; nil }

    press(form, "height.mode", 1)
    press(form, "height.settle_seconds", 1)
    press(form, "anchor.enabled")
    press(form, "input.long_press.hands", -1)
    form.dirty?.should be_true
    config.current.height.mode.should eq "observe"
    repository.save_count.should eq 0
    applied.should be_empty

    press(form, Dashboard::SETTINGS_SAVE)
    form.message.should eq "設定を保存しました"
    form.dirty?.should be_false
    repository.save_count.should eq 1
    applied.size.should eq 1
    config.current.height.mode.should eq "restore"
    config.current.height.settle_seconds.should eq 5.5
    config.current.anchor.enabled.should be_false
    config.current.input.long_press.hands.should eq "either"
  end

  it "小数の行は、刻みで動かして範囲の端で止める" do
    form, config, _ = settings_form
    3.times { press(form, "height.min_correction_m", 1) }
    row(form, "height.min_correction_m").value.should eq "0.08"
    10.times { press(form, "height.min_correction_m", -1) }
    row(form, "height.min_correction_m").value.should eq "0.01"
    100.times { press(form, "anchor.marker_seconds", -1) }
    row(form, "anchor.marker_seconds").value.should eq "0.0"

    press(form, Dashboard::SETTINGS_SAVE)
    config.current.height.min_correction_m.should eq 0.01
    config.current.anchor.marker_seconds.should eq 0.0
  end

  it "キーボードで打った値は範囲の中へ寄せる。数でない入力は受け取らずに知らせる" do
    form, _, _ = settings_form
    type(form, "height.settle_seconds", "12.5")
    row(form, "height.settle_seconds").value.should eq "12.5"
    type(form, "height.settle_seconds", "1e30")
    row(form, "height.settle_seconds").value.should eq "30.0"
    type(form, "xsoverlay.port", "70000")
    row(form, "xsoverlay.port").value.should eq "65535"

    type(form, "height.settle_seconds", "abc")
    row(form, "height.settle_seconds").value.should eq "30.0"
    form.message.should contain "数値以外"

    type(form, "anchor.tracking_system", " lighthouse ")
    press(form, Dashboard::SETTINGS_SAVE)
    form.message.should eq "設定を保存しました"
  end

  it "検証を通らない値は保存せず、理由を出して下書きを残す" do
    form, config, repository = settings_form
    # 下限を上限より大きくする。
    40.times { press(form, "height.max_correction_m", -1) }
    100.times { press(form, "height.min_correction_m", 1) }
    type(form, "anchor.tracking_system", "  ")
    press(form, Dashboard::SETTINGS_SAVE)

    form.message.should start_with "設定を保存できません: "
    form.message.should contain "ほか 1 件"
    repository.save_count.should eq 0
    config.current.height.max_correction_m.should eq 3.0
    form.dirty?.should be_true
  end

  it "元に戻すと、保存してある設定へ戻る" do
    form, _, _ = settings_form
    form.bar.buttons.first.on.should be_false
    press(form, "height.mode", 1)
    form.bar.buttons.first.on.should be_true

    press(form, Dashboard::SETTINGS_DISCARD)
    row(form, "height.mode").value.should eq "記録のみ"
    form.dirty?.should be_false
  end

  it "外で変わった設定は、編集していなければそのまま映し、編集中なら知らせるだけにする" do
    form, config, repository = settings_form
    changed = Config::Root.default
    changed.xsoverlay.port = 50000
    repository.edit_externally(changed.to_json)
    config.reload.should be_empty
    row(form, "xsoverlay.port").value.should eq "50000"
    form.dirty?.should be_false

    press(form, "height.mode", 1)
    changed.xsoverlay.port = 50001
    repository.edit_externally(changed.to_json)
    config.reload.should be_empty
    row(form, "xsoverlay.port").value.should eq "50000"
    row(form, "height.mode").value.should eq "自動で復元"
    form.bar.message.should contain "外で変更"
  end

  it "押した値を元へ戻したあとは、外で変わった設定をそのまま映す" do
    form, config, repository = settings_form
    press(form, "anchor.enabled")
    press(form, "anchor.enabled")

    changed = Config::Root.default
    changed.xsoverlay.port = 50000
    repository.edit_externally(changed.to_json)
    config.reload.should be_empty
    row(form, "xsoverlay.port").value.should eq "50000"
  end

  it "設定ファイルへ書けなかったら、理由を出して下書きを残す" do
    form, config, repository = settings_form
    press(form, "height.mode", 1)
    repository.unwritable = true
    press(form, Dashboard::SETTINGS_SAVE)

    form.message.should start_with "設定を保存できません: "
    config.current.height.mode.should eq "observe"
    row(form, "height.mode").value.should eq "自動で復元"
  end

  it "アプリが書く記録（SteamVR の登録、知らせ済みの版）は、古い下書きで上書きしない" do
    form, config, _ = settings_form
    press(form, "height.mode", 1)
    config.record(&.with_steamvr(true, "C:\\Tools\\KxSleepKeeper.exe")).should be_true
    config.record(&.with_update_notified("9.9.9")).should be_true

    press(form, Dashboard::SETTINGS_SAVE)
    config.current.steamvr.auto_launch_registered.should be_true
    config.current.steamvr.last_exe_path.should eq "C:\\Tools\\KxSleepKeeper.exe"
    config.current.update.notified_version.should eq "9.9.9"
    config.current.height.mode.should eq "restore"
  end

  it "編集中にアプリが記録を書いただけなら、外で変わったとは知らせない" do
    form, config, _ = settings_form
    press(form, "height.mode", 1)
    config.record(&.with_update_notified("9.9.9")).should be_true
    form.tabs
    form.bar.message.should be_empty
    row(form, "height.mode").value.should eq "自動で復元"
  end

  it "更新の適用中は保存しない" do
    hooks = Dashboard::Settings::Hooks.new
    hooks.writable = -> { false }
    form, config, repository = settings_form(hooks: hooks)
    press(form, "height.mode", 1)
    press(form, Dashboard::SETTINGS_SAVE)

    form.message.should contain "更新の適用中"
    repository.save_count.should eq 0
    config.current.height.mode.should eq "observe"
  end

  it "連携とドライバのいまの状態を出す" do
    hooks = Dashboard::Settings::Hooks.new
    hooks.oyasumivr_status = -> { "接続中" }
    hooks.anchor_status = -> { "動作中" }
    form, _, _ = settings_form(hooks: hooks)
    labels = form.tabs.flat_map(&.settings).select(&.kind.note?).map(&.label)
    labels.should contain "現在の状態: 接続中"
    labels.should contain "ドライバ: 動作中"
  end

  it "どのタブの行も、どこかの枚に出て押せる" do
    form, _, _ = settings_form
    view = Dashboard::View.new(->(key : String) { Runtime::I18n.t(key) })
    snapshot = settings_snapshot(form)
    snapshot.settings.each do |tab|
      actions = [] of String
      view.sheet_count(Dashboard::RecordingCanvas.new, snapshot, tab.key).times do |index|
        view.render(Dashboard::RecordingCanvas.new, snapshot, Dashboard::Page::Settings, tab.key, index).each do |hit|
          (hit.y >= 0 && hit.y + hit.h <= Dashboard::View::HEIGHT).should be_true
          actions << hit.action
        end
      end
      tab.settings.each do |setting|
        next if setting.kind.heading? || setting.kind.note?
        reachable = actions.any? do |action|
          action == "edit:#{setting.key}" || action.starts_with?("set:#{setting.key}:")
        end
        reachable.should be_true
      end
      actions.should contain "set:#{Dashboard::SETTINGS_SAVE}:0"
    end
  end

  it "どの言語にも、タブ、行、ボタン、状態の文言がある" do
    Runtime::I18n::LOCALES.each_key do |code|
      Runtime::I18n.locale = code
      form, _, _ = settings_form
      tabs = form.tabs
      texts = tabs.map(&.label) + tabs.flat_map(&.settings).flat_map { |setting| [setting.label, setting.value] }
      texts += form.bar.buttons.map(&.label)
      # 候補から選ぶ行は、すべての候補を回して確かめる。
      tabs.flat_map(&.settings).select(&.kind.choice?).each do |setting|
        10.times do
          press(form, setting.key, 1)
          texts << row(form, setting.key).value
        end
      end
      keys = %w[open close title on off unsaved_close more_errors not_integer not_number updating saved cannot_save]
      texts += keys.map { |key| Runtime::I18n.t("dashboard.settings.#{key}") }
      texts << Runtime::I18n.t("settings.external_change")
      OyasumiVR::Status.each { |status| texts << Runtime::I18n.t("settings.status.oyasumivr.#{status.to_s.underscore}") }
      Anchor::Link.each { |link| texts << Runtime::I18n.t("settings.status.anchor.#{link.to_s.underscore}") }
      texts.each do |text|
        text.should_not start_with("dashboard.")
        text.should_not start_with("settings.")
      end
    end
  end
end
