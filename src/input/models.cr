# コントローラーの入力のコンテキスト。
#
# ボタンの長押しを読み、振動で結果を返す。
# 寝た姿勢のままで切り替えられるように、画面を出さない操作を受け持つ。
module Input
  # どの手のボタンを見るか。
  enum Hands
    Left
    Right
    # どちらかの手で押せばよい。
    Either
    # 両手で同時に押す。寝ている間に片手が偶然押し続ける場合を除ける。
    Both
  end

  # ボタンの名前から EVRButtonId への対応。設定ファイルにはこの名前を書く。
  BUTTONS = {
    "system"           => 0,
    "application_menu" => 1,
    "grip"             => 2,
    "a"                => 7,
    "touchpad"         => 32,
    "trigger"          => 33,
  }

  record Settings,
    enabled : Bool = true,
    # EVRButtonId。
    button : Int32 = 7,
    hands : Hands = Hands::Both,
    # 押し続ける長さ。
    hold : Time::Span = 2.seconds,
    # 結果を振動で返すか。
    haptics : Bool = true

  # 振動の 1 区切り。on の間は震わせ、続く off の間は止める。
  record Buzz, on : Time::Span, off : Time::Span

  # 固定したことを知らせる振動。1 回。
  PATTERN_ANCHORED = [Buzz.new(200.milliseconds, 0.milliseconds)]
  # 解除したことを知らせる振動。2 回。
  PATTERN_RELEASED = [Buzz.new(120.milliseconds, 150.milliseconds), Buzz.new(120.milliseconds, 0.milliseconds)]
  # 操作を受け付け始めたことを知らせる振動。短く 1 回。
  PATTERN_READY = [Buzz.new(60.milliseconds, 0.milliseconds)]
  # 操作が通らなかったことを知らせる振動。短く 4 回。
  PATTERN_FAILED = Array.new(4) { Buzz.new(60.milliseconds, 80.milliseconds) }
end
