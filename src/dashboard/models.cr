require "./overlaykit"

module Dashboard
  # 状態の良し悪し。画面はこの区分から色を決める。
  enum Tone
    # 働いている。
    Ok
    # 働いているが、利用者が知っておくべきことがある。
    Warn
    # 働いていない。
    Ng
    # 良し悪しを付けない（無効にしている、分からない）。
    Muted
    # 良し悪しではなく、種類を見分けるための色。
    Accent
  end

  # 上に並べる札 1 枚。見出し、いまの状態、その良し悪し、下に添える 1 行を持つ。
  record Card, title : String, value : String, tone : Tone, detail : String = ""

  # 札の下に並べるボタン 1 つ。action は押されたときに伝える名前である。
  record Button, label : String, action : String

  # 直近の記録の 1 行。label は記録の種類を表す短い文字列である。
  record Row, at : Time, label : String, label_tone : Tone, text : String

  # 設定画面の行（Setting）、タブ（SettingsTab）、下の帯（SettingsBar）の型は、ライブラリのものを使う（overlaykit.cr）。

  # 下の帯のボタンのうち、画面の進め方（usecase.cr）も知っている名前。
  # 保存は設定画面の中身（settings.cr）が受け、取り消しは、保存せずに戻るときに画面の進め方が頼む。
  SETTINGS_SAVE    = "action.save"
  SETTINGS_DISCARD = "action.discard"

  # 画面のどのページを出しているか。
  enum Page
    # 状態と直近の記録。
    Status
    # 設定。
    Settings
    # 使い方。操作の方法を、いまの設定に合わせて案内する。
    Guide
  end

  # 画面へ出す、ある時点の内容。同じ値なら同じ画面になる。
  #
  # 文字列は言語を選んだあとのもので、画面（view.cr）はここにある文字列をそのまま描く。
  record Snapshot,
    # 見出しの右に出す補足。睡眠モードの状態を出す。
    note : String,
    cards : Array(Card),
    buttons : Array(Button),
    # ボタンを押した結末。無ければ空にする。
    notice : String,
    rows : Array(Row),
    # 設定画面に並べるタブ。空なら設定のボタンを出さない。
    settings : Array(SettingsTab) = [] of SettingsTab,
    settings_bar : SettingsBar = SettingsBar.new,
    # 使い方のページに並べるタブ。空なら使い方のボタンを出さない。
    guide : Array(SettingsTab) = [] of SettingsTab
end
