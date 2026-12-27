require "json"
require "./win32"

module Runtime
  # UI 文字列の辞書。
  #
  # 対象はトレイのメニューとツールチップとバルーンである。
  #
  # 例外の本文は対象にしない。バルーンの本文は exception.message であり、
  # その多くは標準ライブラリと OS が作る診断のための文字列である。
  # 自前の raise だけを辞書へ載せても、本文は訳せるものと訳せないものが混ざるだけになる。
  # 何が壊れたかは辞書で訳した題が伝え、本文は不具合の報告に使う詳細として扱う。
  #
  # 設定の検証エラーも対象にしない。同じ文字列がバルーンとログの両方へ出るため、
  # ここで引くと「設定の検証エラー: ...」のログが混在言語になる。
  #
  # 日本語は敬体で書く。
  # このリポジトリの文書はである体で書くが、ここの文字列は利用者へ宛てるものであり、
  # 同じ文体を持ち込むと指示が事実の記述に読める。
  # 「設定を確かめる。」は指示ではなく手控えであり、「設定を確認してください。」が指示である。
  #
  # 通知の本文は末尾に句点を置かない。
  # 文が 2 つ以上あるときの区切りの句点は残す。
  # バルーンは短い断片として読まれるため、閉じの句点が余計に見える。
  #
  # トレイメニューの項目名は敬体にしない。
  # 「設定を再読み込み」「終了」のような操作の名前であり、文ではない。
  #
  # 翻訳はコンパイル時に埋め込む。配布物は exe 1 ファイルであり、
  # 翻訳ファイルを exe の隣へ置く方式はその決定と衝突するためである。
  module I18n
    LOCALES = {
      "ja" => Hash(String, String).from_json({{ read_file("#{__DIR__}/../../locales/ja.json") }}),
      "en" => Hash(String, String).from_json({{ read_file("#{__DIR__}/../../locales/en.json") }}),
    }

    # ja を正とする。en に無いキーは ja の文字列で表示される。
    DEFAULT_LOCALE = "ja"

    PLACEHOLDER = /\{(\w+)\}/

    # GetUserDefaultUILanguage の下位 10 ビットが主言語を表す。日本語は 0x11。
    LANG_JAPANESE = 0x11_u16

    @@locale : String = DEFAULT_LOCALE

    def self.locale : String
      @@locale
    end

    # 起動時に一度だけ呼ぶ。
    # 動作中に切り替えると、出し終えた文字列と新しい文字列で言語が混ざる。
    def self.locale=(locale : String) : String
      @@locale = LOCALES.has_key?(locale) ? locale : DEFAULT_LOCALE
    end

    # 設定の language の値から使うロケールを決める。
    # "auto" と想定外の値は OS の表示言語に従う。想定外の値は検証が弾くため、
    # ここへ来るのは検証を通らない経路（読めなかった設定の既定値など）に限られる。
    def self.resolve(setting : String) : String
      LOCALES.has_key?(setting) ? setting : system_locale
    end

    def self.system_locale : String
      {% if flag?(:windows) %}
        primary = LibWin32.get_user_default_ui_language & 0x3FF_u16
        primary == LANG_JAPANESE ? "ja" : "en"
      {% else %}
        # Windows 以外で動くのは spec と型検査だけである。結果を環境に依らせない。
        DEFAULT_LOCALE
      {% end %}
    end

    def self.t(key : String) : String
      LOCALES[@@locale][key]? || LOCALES[DEFAULT_LOCALE][key]? || key
    end

    # ログへ出すための文字列。選択言語に依らず既定の言語で引く。
    # ログは開発者が読むものであり、実行環境ごとに言語が変わると読み比べられない。
    def self.log_text(key : String) : String
      LOCALES[DEFAULT_LOCALE][key]? || key
    end

    # プレースホルダ（{status} など）を値で置き換える。
    def self.t(key : String, vars : Hash(String, String)) : String
      format(t(key), vars)
    end

    # 1 回の走査で置き換えるのは、値に含まれる { } を再解釈しないためである。
    def self.format(text : String, vars : Hash(String, String)) : String
      text.gsub(PLACEHOLDER) do |match, m|
        vars[m[1]]? || match
      end
    end
  end
end
