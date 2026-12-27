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
    rows : Array(Row)
end
