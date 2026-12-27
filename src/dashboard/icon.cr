require "./overlaykit"

module Dashboard
  # ダッシュボードのタブに付けるアイコン。
  #
  # SteamVR は、タブの一覧に各アプリの小さな画像を並べる。渡さなければ、タブは空の枠で出る。
  # 画像のファイルを配布物へ足さずに済むよう、画面と同じ Canvas で描く。
  #
  # 絵柄は三日月で、実行ファイルのアイコン（tools/generate_icon.py）と同じ数値で描く。
  #
  # 版の名前に -test が付くプレリリースでは、地と印の色を入れ替える。
  # 安定版と並べて入れているときに、どちらが動いているかをタブの一覧で見分けられる。
  module Icon
    SIZE = 128

    PANEL       = Color.hex(0x1f232b)
    ACCENT      = Color.hex(0x5aa9ff)
    TRANSPARENT = Color.new(0.0, 0.0, 0.0, 0.0)

    # プレリリースの版の名前に付く印。運用しているタグは X.Y.Z と X.Y.Z-testN だけである。
    TEST_MARK = "-test"

    # 以下は一辺に対する比である。tools/generate_icon.py と揃える。
    #
    # 地の外側の余白と、角の丸み。
    INSET  = 0.06
    CORNER =  0.2
    # 月の円と、それを欠けさせる円。欠けさせる円を右上へずらして、左下に弧を残す。
    MOON_RADIUS =  0.3
    CUT_RADIUS  = 0.26
    CUT_X       = 0.13
    CUT_Y       = -0.1

    # その版のアイコンで、地と印の色を入れ替えるか。
    def self.inverted?(version : String) : Bool
      version.includes?(TEST_MARK)
    end

    # canvas の全体へ描く。正方形の描画先を渡す。inverted なら、地と印の色を入れ替える。
    def self.render(canvas : Canvas, inverted : Bool = false) : Nil
      background, glyph = inverted ? {ACCENT, PANEL} : {PANEL, ACCENT}
      size = canvas.width.to_f
      center = size / 2
      canvas.clear(TRANSPARENT)
      canvas.fill_rect(size * INSET, size * INSET, size * (1 - INSET * 2), size * (1 - INSET * 2), background, radius: size * CORNER)

      # 月の円を印の色で塗り、ずらした円を地の色で重ねて欠けさせる。
      moon = size * MOON_RADIUS
      canvas.fill_rect(center - moon, center - moon, moon * 2, moon * 2, glyph, radius: moon)
      cut = size * CUT_RADIUS
      cut_x = center + size * CUT_X
      cut_y = center + size * CUT_Y
      canvas.fill_rect(cut_x - cut, cut_y - cut, cut * 2, cut * 2, background, radius: cut)
    end
  end
end
