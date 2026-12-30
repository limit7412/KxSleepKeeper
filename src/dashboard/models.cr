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

  # 札 1 枚。見出し、いまの状態、その良し悪し、添える 1 行を持つ。
  record Card, title : String, value : String, tone : Tone, detail : String = ""

  # ボタン 1 つ。action は押されたときに伝える名前である。
  #
  # primary は、入と切を切り替えるボタンが入であることを塗って見せる。
  # enabled が偽のボタンは、押せない色で出す。押しても何も起きない理由を、置いたままの字で伝える。
  record Button, label : String, action : String, primary : Bool = false, enabled : Bool = true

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
    # 足の固定方向の設定。上から見た体の図の上で、矢印を回して向きを決める。
    Direction
    # 足の向きの固定に使うドライバの導入と取り外し。
    Driver
    # 本体の更新の確認、ダウンロード、適用。
    Update
  end

  # 更新のページの内容。
  #
  # 左のボタンは確認、右のボタンは次に進める操作（ダウンロードか適用）である。
  # 右のボタンは進み具合で役目が替わるので、押されたときに伝える名前も一緒に持つ。
  # 押せないボタンも出す。いま何が進んでいるのかを、ボタンの字で伝えるためである。
  record UpdatePanel,
    value : String,
    tone : Tone,
    detail : String,
    lines : Array(String),
    notes : Array(String),
    check_label : String,
    can_check : Bool,
    next_label : String,
    next_action : String,
    can_next : Bool,
    # 右のボタンが、本体を入れ替えて起動し直す操作か。真なら 2 回押して行う。
    restarts : Bool = false,
    # 利用者が進められる更新があるか。真の間は、状態のページの「更新」のボタンを目立たせる。
    attention : Bool = false,
    # ダウンロードや適用の結末。無ければ空にする。
    notice : String = ""

  # ドライバのページの内容。
  #
  # lines は状態の下に並べる 1 行ずつの情報、notes は折り返して出す注記である。
  # 押せないボタンも出す。何ができないのかを、ボタンの字で伝えるためである。
  record DriverPanel,
    value : String,
    tone : Tone,
    detail : String,
    lines : Array(String),
    notes : Array(String),
    install_label : String,
    can_install : Bool,
    remove_label : String,
    can_remove : Bool,
    # 導入や取り外しの結末。無ければ空にする。
    notice : String = ""

  # 状態のページに出す、足の固定方向の帯。足アンカーの区画の中に置く。
  #
  # degrees は保存してある向き（度）で、決めていなければ nil にする。帯の左の小さな図に使う。
  record DirectionBand,
    title : String,
    value : String,
    tone : Tone,
    detail : String,
    auto_label : String,
    auto_on : Bool,
    set_label : String,
    degrees : Float64?

  # 足の固定方向を決める画面の内容。
  #
  # degrees は決めようとしている向き（度）である。0 はスタンディング空間の +Z、正は +X の側を指す。
  # hips と feet は、頭から見た腰と足の水平の位置（メートル、x と z）で、読めなければ nil にする。
  record AimPage,
    degrees : Float64,
    value : String,
    detail : String,
    tone : Tone,
    dirty : Bool,
    can_fit : Bool,
    # コントローラーで向きを決めている最中か。
    steering : Bool = false,
    steer_label : String = "",
    note : String = "",
    hips : {Float64, Float64}? = nil,
    feet : {Float64, Float64}? = nil

  # 状態のページの区画 1 つ。機能（高さの保護、足アンカー）ごとに、状態と操作をまとめる。
  #
  # card の見出しが区画の見出しになる。buttons はその機能の操作で、区画の下に並べる。
  # direction は足の固定方向の帯で、足アンカーの区画だけが持つ。
  record Section, card : Card, buttons : Array(Button), direction : DirectionBand? = nil

  # 使い方のページの図の種類。
  enum GuideFigure
    # 足の向きの固定。寝ている人、長押しするコントローラー、体の上の矢印を描く。
    Anchor
    # 高さの保護。寝ている人と、ずれた床、戻す向きを描く。
    Height
  end

  # 使い方のページのタブ 1 つ。VR 空間での見え方を描いた図と、短い文を持つ。
  #
  # lines は図の横に並べる文、captions は図の中に添える短い文字である。
  # left と right は、長押しで押すコントローラーを図で目立たせるかを表す。
  # marker は、体の上の矢印を図に描くかを表す。
  record GuideTab,
    key : String,
    label : String,
    figure : GuideFigure,
    lines : Array(String),
    captions : Array(String) = [] of String,
    left : Bool = false,
    right : Bool = false,
    marker : Bool = false

  # 画面へ出す、ある時点の内容。同じ値なら同じ画面になる。
  #
  # 文字列は言語を選んだあとのもので、画面（view.cr）はここにある文字列をそのまま描く。
  record Snapshot,
    # 見出しの右に出す補足。睡眠モードの状態を出す。
    note : String,
    # どの機能にも関わる状態の札（トラッキング、睡眠モード）。区画の上に並べる。
    cards : Array(Card),
    # 機能ごとの区画。高さの保護、足アンカーの順に並べる。
    sections : Array(Section),
    # ボタンを押した結末。無ければ空にする。
    notice : String,
    rows : Array(Row),
    # 設定画面に並べるタブ。空なら設定のボタンを出さない。
    settings : Array(SettingsTab) = [] of SettingsTab,
    settings_bar : SettingsBar = SettingsBar.new,
    # 使い方のページに並べるタブ。空なら使い方のボタンを出さない。
    guide : Array(GuideTab) = [] of GuideTab,
    # 足の固定方向を決める画面の内容。nil の間は、その画面を出さない。
    aim : AimPage? = nil,
    # ドライバのページの内容。nil の間は、そのページも、開くボタンも出さない。
    driver : DriverPanel? = nil,
    # 更新のページの内容。nil の間は、そのページも、開くボタンも出さない。
    update : UpdatePanel? = nil
end
