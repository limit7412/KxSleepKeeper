require "log"
require "json"
require "./models"
require "./repository"

module Config
  # 検証エラー 1 件。
  # section は、設定のどのまとまりの誤りかを利用者へ示すための見出しである。
  struct ValidationError
    getter section : String
    getter message : String

    def initialize(@section : String, @message : String)
    end

    def to_s(io : IO) : Nil
      io << section << ": " << message
    end
  end

  # 設定の検証、保存、再読み込み、各 usecase への反映を担う。
  class Usecase
    Log = ::Log.for("config")

    LOG_LEVELS      = %w[trace debug info notice warn error fatal none]
    LANGUAGES       = %w[auto ja en]
    UPDATE_CHANNELS = %w[stable test]
    HEIGHT_MODES    = %w[off observe restore]
    ANCHOR_MODES    = %w[direction freeze]
    INPUT_BUTTONS   = %w[system application_menu grip a touchpad trigger]
    INPUT_HANDS     = %w[left right either both]

    # 高さの保護の数値として受け入れる範囲。
    #
    # 待つ秒数の下限は、復帰後の高さを測るのに要る長さである。
    # ずれの上限を 10 メートルで切るのは、それを超える値を直す場面が部屋の中に無いためである。
    HEIGHT_SETTLE_SECONDS = 1.0..30.0
    # 矢印を出す秒数。0 は出さないことを表す。
    ANCHOR_MARKER_SECONDS = 0.0..60.0
    # 横になってから固定するまでに待つ秒数。短すぎると、寝返りの途中で固定する。
    ANCHOR_LIE_SECONDS = 1.0..120.0
    # 固定方向（度）。
    ANCHOR_DIRECTION_DEG = -180.0..180.0
    # 長押しの秒数。短すぎると、持ち直しただけで切り替わる。
    INPUT_HOLD_SECONDS    = 0.5..10.0
    HEIGHT_MIN_CORRECTION = 0.01..1.0
    HEIGHT_MAX_CORRECTION = 0.1..10.0

    # 検証を通った設定を各 usecase へ流すためのフック。
    # composition root がスナップショットの差し替えを登録する。
    property on_apply : Proc(Root, Nil) = ->(_root : Root) { }

    getter current : Root
    getter repository : Repository

    # current が設定ファイルの内容かどうか。
    # 読めなかったときは既定値で動くため、その内容でファイルを書き戻してはならない。
    getter? readable : Bool = true

    def initialize(@repository : Repository, @current : Root = Root.default)
    end

    # 起動時の読み込み。
    # 設定ファイルが無ければ初期設定を書き出し、壊れていれば初期設定で起動する。
    def load : Array(ValidationError)
      unless @repository.exists?
        @current = Root.default
        @repository.save(@current)
        Log.info { "初期設定を書き出した: #{@repository.path}" }
        return [] of ValidationError
      end

      root = @repository.load
      errors = validate(root)
      if errors.empty?
        @current = root
        @readable = true
        @on_apply.call(@current)
      else
        @readable = false
        Log.error { "設定の検証に失敗したため初期設定で起動する: #{errors.join(" / ")}" }
      end
      errors
    rescue ex : JSON::Error | File::Error
      @readable = false
      Log.error(exception: ex) { "設定ファイルを読めなかったため初期設定で起動する" }
      [ValidationError.new("全般", "設定ファイルを読めなかった: #{ex.message}")]
    end

    # 手動編集後の取り込み（トレイメニューの「設定を再読み込み」）。
    # 不正な JSON を読んだ場合は直前の有効な設定で動作を続ける。
    def reload : Array(ValidationError)
      root = @repository.load
      errors = validate(root)
      if errors.empty?
        @current = root
        @readable = true
        @on_apply.call(@current)
        Log.info { "設定を再読み込みした" }
      else
        @readable = false
        Log.error { "再読み込みした設定が不正なため直前の設定を維持する: #{errors.join(" / ")}" }
      end
      errors
    rescue ex : JSON::Error | File::Error
      @readable = false
      Log.error(exception: ex) { "設定ファイルを読めなかったため直前の設定を維持する" }
      [ValidationError.new("全般", "設定ファイルを読めなかった: #{ex.message}")]
    end

    # 保存は全項目が有効なときだけ行う。
    # 保存が通ったときだけスナップショットを差し替えるため、検証エラーは現在の動作に影響しない。
    #
    # 設定ファイルを読めていない間は、書き出さずに反映だけを行う。
    # このとき current は既定値であり、書き戻すと利用者の設定ごとファイルを失う。
    # 読めなかったファイルはそのまま残してあり、利用者が直せる状態にしておく必要がある。
    #
    # overwrite_unreadable は、利用者が設定画面で全項目を確かめて保存したときに真にする。
    # 壊れたファイルを画面から直す操作そのものなので、ここは書き出さなければならない。
    def save(root : Root, overwrite_unreadable : Bool = false) : Array(ValidationError)
      errors = validate(root)
      return errors unless errors.empty?

      if @readable || overwrite_unreadable
        @repository.save(root)
        @readable = true
        Log.info { "設定を保存した" }
      else
        Log.warn { "設定ファイルを読めていないため、書き出さずに反映だけを行う: #{@repository.path}" }
      end

      @current = root
      @on_apply.call(@current)
      errors
    end

    # アプリ自身が書き込む記録だけを書き戻す。
    #
    # 利用者が設定画面から保存する save とは分けてある。
    # あちらは全項目を画面で確かめたうえでの明示的な上書きである。
    # こちらは SteamVR の同期や更新の確認から、利用者の操作を伴わずに走る。
    # メモリ上のスナップショットで全体を置き換えると、その間の手編集を警告なしに失う。
    #
    # 渡すブロックは、書き戻す元になる設定を受け取って、記録を載せ替えたものを返す。
    # 記録がディスクへ書けたかを返す。書けなかった場合、呼び出し側は次の機会に呼び直せる。
    #
    # 書き戻す元は、そのつどディスクから読む。
    # メモリ上の設定がディスクと一致しているかを更新時刻から判断することはできない。
    # 内容と更新時刻は別々の呼び出しで得るものであり、その隙間に書かれると食い違う。
    # 読んでから書くまでは短く、隙間は書き出す直前の見直しで狭められる。
    # 一方、読み込みから次の書き戻しまでを一致していると見なすと、その間ずっと食い違いうる。
    #
    # 読んだ内容は動作へ反映しない。current へ載せるのは記録だけである。
    # 利用者が「設定を再読み込み」を押す前に、編集の途中のものへ勝手に切り替わるのを避ける。
    # 読んだ内容はディスクへ書いた側に残っているので、次の読み込みで揃う。
    #
    # 記録そのものは、書けたかどうかに関わらず動作へ反映する。
    # 反映しないと、たとえば自動起動の登録が決着しないままになり、
    # 再試行の条件が成立し続けて 60 秒ごとに登録し直すことになる。
    def record(& : Root -> Root) : Bool
      before = @repository.modified_at

      base = read_for_record
      unless base
        apply_record(yield @current)
        return false
      end

      root = yield base
      errors = validate(root)
      unless errors.empty?
        # 読んだ設定が検証を通らない。記録だけを載せて書き戻すと、
        # 利用者が直している途中のファイルを不正なまま固定してしまう。
        Log.warn { "書き戻す元の設定が検証を通らないため記録の書き戻しを見送る: #{errors.join(" / ")}" }
        apply_record(yield @current)
        return false
      end

      # 読んでから書くまでの間に編集されていないかを見る。
      # ここで防げるのは読み取りと書き出しの隙間だけであり、
      # 書き出しそのものと同時の編集は防げない。それでも、
      # この record が守ろうとしている手編集の消失を、同じ処理の中で
      # 起こさないだけの意味はある。
      if changed_since?(before)
        Log.warn { "書き出す直前に設定ファイルが変更されたため記録の書き戻しを見送る: #{@repository.path}" }
        apply_record(yield @current)
        return false
      end

      begin
        @repository.save(root)
      rescue ex : IO::Error | JSON::Error
        # 書き出せなかった。読み取り専用、容量の不足、一時的なロックがこれにあたる。
        # ここで抜けると、記録が動作へ反映されないまま呼び出し側にも伝わらない。
        # 自動起動の登録なら決着がつかず 60 秒ごとの登録し直しが続き、
        # 更新の通知なら書き直しの保留も立たない。書けなかった経路へ畳む。
        Log.warn(exception: ex) { "設定ファイルへ書き出せなかったため反映だけを行う: #{@repository.path}" }
        apply_record(yield @current)
        return false
      end

      apply_record(yield @current)
      true
    end

    # 書き戻す元になる設定をディスクから読む。読めなければ nil を返す。
    #
    # 起動時に読めなかったファイルも、ここでは読み直す。
    # 利用者が直せば、そのまま記録を書き戻せるようになる。
    # 読み直さずに readable? だけを見ると、直っていても
    # 「設定を再読み込み」を押すまで記録が一度も残らない。
    #
    # 読めないものへ記録を載せることはできない。
    # 全体を上書きすれば書けるが、それでは利用者の設定ごと失う。
    private def read_for_record : Root?
      @repository.load
    rescue ex : JSON::Error | File::Error
      Log.warn(exception: ex) { "設定ファイルを読めなかったため記録の書き戻しを見送る: #{@repository.path}" }
      nil
    end

    # 読み取りの時点から設定ファイルが変わっているか。
    # どちらかの更新時刻を取れない場合は、変わっていないものとして進める。
    # 取れないことを理由に書き戻しを止めると、更新時刻を持たない環境で
    # 記録が一度も残らなくなる。
    private def changed_since?(before : Time?) : Bool
      return false unless before

      now = @repository.modified_at
      return false unless now

      now != before
    end

    # 記録を載せた設定を動作へ反映する。
    #
    # on_apply は呼ばない。あれは設定全体を各 usecase へ配り直すものであり、
    # チャンネルを変えたときの更新の確認までを行う。
    # record が触るのは steamvr と update.notified_version、
    # すなわちどれもそこで配られない項目だけである。
    #
    # 呼ぶと実害がある。記録が書けない間は 60 秒ごとに書き直しを試みるため、
    # そのたびに設定全体の再適用が走り、未確認のチャンネルがあれば
    # 24 時間ごとのはずの更新の確認まで毎分走ることになる。
    private def apply_record(root : Root) : Nil
      errors = validate(root)
      unless errors.empty?
        Log.warn { "記録を載せた設定が検証を通らないため反映しない: #{errors.join(" / ")}" }
        return
      end

      @current = root
    end

    def validate(root : Root) : Array(ValidationError)
      errors = [] of ValidationError
      unless LOG_LEVELS.includes?(root.log_level)
        errors << ValidationError.new("全般", "log_level は #{LOG_LEVELS.join(" / ")} のいずれかで指定する")
      end
      unless LANGUAGES.includes?(root.language)
        errors << ValidationError.new("全般", "language は #{LANGUAGES.join(" / ")} のいずれかで指定する")
      end
      unless UPDATE_CHANNELS.includes?(root.update.channel)
        errors << ValidationError.new(
          "全般",
          "update.channel は #{UPDATE_CHANNELS.join(" / ")} のいずれかで指定する",
        )
      end
      validate_height(root.height, errors)
      unless (1..60).includes?(root.sleep.oyasumivr.poll_interval_s)
        errors << ValidationError.new("睡眠モード", "sleep.oyasumivr.poll_interval_s は 1 から 60 の範囲で指定する")
      end
      validate_anchor(root.anchor, errors)
      validate_anchor_auto(root.anchor, errors)
      validate_long_press(root.input.long_press, errors)
      unless (1..65535).includes?(root.xsoverlay.port)
        errors << ValidationError.new("XSOverlay", "xsoverlay.port は 1 から 65535 の範囲で指定する")
      end
      errors
    end

    private def validate_anchor(anchor : AnchorSection, errors : Array(ValidationError)) : Nil
      unless ANCHOR_MODES.includes?(anchor.mode)
        errors << ValidationError.new("足アンカー", "anchor.mode は #{ANCHOR_MODES.join(" / ")} のいずれかで指定する")
      end
      if anchor.tracking_system.strip.empty?
        errors << ValidationError.new("足アンカー", "anchor.tracking_system は空にできない")
      end
      unless ANCHOR_MARKER_SECONDS.includes?(anchor.marker_seconds)
        errors << ValidationError.new(
          "足アンカー",
          "anchor.marker_seconds は #{ANCHOR_MARKER_SECONDS.begin} から #{ANCHOR_MARKER_SECONDS.end} の間で指定する",
        )
      end
    end

    private def validate_anchor_auto(anchor : AnchorSection, errors : Array(ValidationError)) : Nil
      unless ANCHOR_LIE_SECONDS.includes?(anchor.lie_seconds)
        errors << ValidationError.new(
          "足アンカー",
          "anchor.lie_seconds は #{ANCHOR_LIE_SECONDS.begin} から #{ANCHOR_LIE_SECONDS.end} の間で指定する",
        )
      end
      direction = anchor.direction_deg
      if direction && !ANCHOR_DIRECTION_DEG.includes?(direction)
        errors << ValidationError.new(
          "足アンカー",
          "anchor.direction_deg は #{ANCHOR_DIRECTION_DEG.begin} から #{ANCHOR_DIRECTION_DEG.end} の間で指定するか、null にする",
        )
      end
    end

    private def validate_long_press(long_press : LongPressSection, errors : Array(ValidationError)) : Nil
      unless INPUT_BUTTONS.includes?(long_press.button)
        errors << ValidationError.new("操作", "input.long_press.button は #{INPUT_BUTTONS.join(" / ")} のいずれかで指定する")
      end
      unless INPUT_HANDS.includes?(long_press.hands)
        errors << ValidationError.new("操作", "input.long_press.hands は #{INPUT_HANDS.join(" / ")} のいずれかで指定する")
      end
      unless INPUT_HOLD_SECONDS.includes?(long_press.hold_seconds)
        errors << ValidationError.new(
          "操作",
          "input.long_press.hold_seconds は #{INPUT_HOLD_SECONDS.begin} から #{INPUT_HOLD_SECONDS.end} の間で指定する",
        )
      end
    end

    private def validate_height(height : HeightSection, errors : Array(ValidationError)) : Nil
      unless HEIGHT_MODES.includes?(height.mode)
        errors << ValidationError.new("高さの保護", "height.mode は #{HEIGHT_MODES.join(" / ")} のいずれかで指定する")
      end
      unless HEIGHT_SETTLE_SECONDS.includes?(height.settle_seconds)
        errors << ValidationError.new(
          "高さの保護",
          "height.settle_seconds は #{HEIGHT_SETTLE_SECONDS.begin} から #{HEIGHT_SETTLE_SECONDS.end} の間で指定する",
        )
      end
      unless HEIGHT_MIN_CORRECTION.includes?(height.min_correction_m)
        errors << ValidationError.new(
          "高さの保護",
          "height.min_correction_m は #{HEIGHT_MIN_CORRECTION.begin} から #{HEIGHT_MIN_CORRECTION.end} の間で指定する",
        )
      end
      unless HEIGHT_MAX_CORRECTION.includes?(height.max_correction_m)
        errors << ValidationError.new(
          "高さの保護",
          "height.max_correction_m は #{HEIGHT_MAX_CORRECTION.begin} から #{HEIGHT_MAX_CORRECTION.end} の間で指定する",
        )
      end
      # 下限が上限以上だと、直す範囲が空になる。
      # 動かす設定のまま何も直さない状態を、設定の誤りとして知らせる。
      unless height.min_correction_m < height.max_correction_m
        errors << ValidationError.new("高さの保護", "height.min_correction_m は height.max_correction_m より小さくする")
      end
    end
  end
end
