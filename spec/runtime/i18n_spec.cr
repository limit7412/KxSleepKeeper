require "../spec_helper"
require "../../src/runtime/i18n"

# 辞書は ja を正とする。
# キーやプレースホルダの食い違いはコンパイルでは見つからないため、ここで機械的に守る。
describe Runtime::I18n do
  after_each { Runtime::I18n.locale = Runtime::I18n::DEFAULT_LOCALE }

  it "全ロケールでキーの集合が一致する" do
    ja_keys = Runtime::I18n::LOCALES["ja"].keys.sort!
    Runtime::I18n::LOCALES.each do |locale, table|
      table.keys.sort!.should eq(ja_keys), "ロケール #{locale} のキーが ja と食い違っている"
    end
  end

  # プレースホルダが翻訳で欠けると、値が埋まらないまま表示される。
  it "全ロケールでプレースホルダが一致する" do
    ja = Runtime::I18n::LOCALES["ja"]
    mismatched = [] of String
    Runtime::I18n::LOCALES.each do |locale, table|
      next if locale == "ja"
      table.each do |key, text|
        placeholders = text.scan(Runtime::I18n::PLACEHOLDER).map(&.[0]).sort!
        expected = ja[key].scan(Runtime::I18n::PLACEHOLDER).map(&.[0]).sort!
        mismatched << "#{locale}: #{key}" unless placeholders == expected
      end
    end
    mismatched.should be_empty
  end

  it "ロケールに応じた文字列を返す" do
    Runtime::I18n.t("tray.menu.quit").should eq "終了"

    Runtime::I18n.locale = "en"
    Runtime::I18n.t("tray.menu.quit").should eq "Quit"
  end

  it "どのロケールにも無いキーはキー名のまま返す" do
    Runtime::I18n.t("no.such.key").should eq "no.such.key"
  end

  # 辞書にはまだプレースホルダを持つ文言が無いため、置き換えは渡した文字列で確かめる。
  it "プレースホルダを値で置き換え、値の無いものは残す" do
    Runtime::I18n.format("高さ {height} m", {"height" => "1.2"}).should eq "高さ 1.2 m"
    Runtime::I18n.format("高さ {height} m", {} of String => String).should eq "高さ {height} m"
  end

  # 値に含まれる { } を、もう一度プレースホルダとして読まない。
  it "置き換えた値を再解釈しない" do
    Runtime::I18n.format("{a}", {"a" => "{b}", "b" => "x"}).should eq "{b}"
  end

  it "知らないロケールを設定しようとしたら既定へ倒す" do
    Runtime::I18n.locale = "fr"
    Runtime::I18n.locale.should eq Runtime::I18n::DEFAULT_LOCALE
  end

  describe ".resolve" do
    it "明示された ja と en はそのまま使う" do
      Runtime::I18n.resolve("ja").should eq "ja"
      Runtime::I18n.resolve("en").should eq "en"
    end

    # Windows 以外では system_locale が既定値に固定される。
    # auto の実際の判定（OS の表示言語）は実機でしか確かめられない。
    it "auto と想定外の値は OS の表示言語に従う" do
      Runtime::I18n.resolve("auto").should eq Runtime::I18n.system_locale
      Runtime::I18n.resolve("fr").should eq Runtime::I18n.system_locale
    end
  end
end
