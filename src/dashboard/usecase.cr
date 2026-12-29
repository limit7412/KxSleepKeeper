require "log"
require "./overlaykit"
require "./icon"
require "./models"
require "./presenter"
require "./view"

module Dashboard
  # ダッシュボードのタブを出し、状態が変わったら描き直す。
  #
  # SteamVR が動いていない間は何も出せない。間隔を空けてつなぎ直し、つながったらタブを作る。
  # どこで失敗しても高さの保護は続ける。この画面は見るためのもので、無くても補正は働く。
  #
  # SteamVR へ出す手段（repository）、描画先（canvas）、画面へ出す内容（snapshot）、
  # ボタンが押されたときの処理（press）、設定の変え方（change、input）は、どれも外から渡す。
  #
  # レーザーで押された位置は、直前に描いた画面の押せる場所と突き合わせる。
  # ページ（状態、設定、使い方、足の固定方向、ドライバ、更新）の行き来はここで済ませ、設定の変更は change へ頼む。
  class Usecase
    Log = ::Log.for("dashboard")

    OVERLAY_KEY = "kairo.kxsleepkeeper.dashboard"
    # タブの幅（メートル）。同じ作者のほかのアプリのタブと同じ値である。
    WIDTH_M = 2.4_f32

    # SteamVR へつなぎ直す間隔。
    RETRY_INTERVAL = 30.seconds
    # 状態を見て描き直す間隔。
    REFRESH_INTERVAL = 1.second

    def initialize(
      @repository : OverlayRepository,
      @view : View,
      @name : String,
      @canvas : -> Canvas?,
      @snapshot : -> Snapshot,
      # タブのアイコンを描く先を作る。nil を返すと、アイコンは付けない。
      @icon_canvas : -> Canvas? = -> { nil.as(Canvas?) },
      # 状態のページのボタンが押されたことを伝える。ボタンの action を受け取る。
      # 行った結果は、次に snapshot が返す内容へ表れる。
      @press : Proc(String, Nil) = ->(_action : String) { },
      # タブのアイコンの地と印の色を入れ替えるか。プレリリースの版で真にする。
      @icon_inverted : Bool = false,
      # 設定の変更を頼む。項目の名前と向き（-1、0、1）を受け取る。
      # 変えた結果は、次に snapshot が返す内容へ表れる。
      @change : Proc(String, Int32, Nil) = ->(_key : String, _direction : Int32) { },
      # キーボードで打った文字を渡す。項目の名前と、打った文字を受け取る。
      @input : Proc(String, String, Nil) = ->(_key : String, _text : String) { },
    )
      @page = Page::Status
      @drawn_page = Page::Status
      # 設定のページで開いているタブの名前。nil なら先頭のタブを開く。
      @tab = nil.as(String?)
      # 使い方のページで開いているタブの名前。設定のページのタブとは別に覚える。
      # 使い方を読んで設定へ戻ったときに、設定のページで開いていたタブを残すためである。
      @guide_tab = nil.as(String?)
      @drawn_tab = nil.as(String?)
      # 開いているタブの何枚目を出しているか。
      @scroll = 0
      @drawn_scroll = 0
      # 中で送れる欄の、何行目から出しているか。欄を送る処理（掴んで送る、惰性、スティック）はライブラリの Scroller が受け持つ。
      @scroller = OvrOverlaykit::Scroller.new(@view.settings_page)
      @drawn_inner = 0
      # キーボードで打っている項目の名前。打っていなければ nil。
      @editing = nil.as(String?)
      # 保存せずに戻ろうとしたことを、いちど知らせたか。知らせたあとにもういちど押すと、変更を捨てて戻る。
      @close_warned = false
      # ドライバの取り外しを、いちど押したか。押したあとにもういちど押すと、取り外す。
      @remove_warned = false
      # 更新の適用を、いちど押したか。押したあとにもういちど押すと、本体を入れ替えて起動し直す。
      @apply_warned = false
      @drawn_confirm = false
      @drawn_notice = ""
      @hits = [] of Hit
      @drawn = nil.as(Snapshot?)
      # つなぎ直し、SteamVR の終了、タブの作り直しは、ライブラリの DashboardTab が受け持つ。
      @overlay_tab = OvrOverlaykit::DashboardTab.new(@repository, OVERLAY_KEY, @name, WIDTH_M, retry_interval: RETRY_INTERVAL)
      @overlay_tab.on_create = ->(handle : UInt64) { prepare(handle) }
      @overlay_tab.on_lose = -> { forget }
      @next_refresh = Time.instant
      @canvas_failed = false
    end

    def active? : Bool
      @overlay_tab.active?
    end

    getter page : Page

    # 足の固定方向を決める画面を、利用者が見ているか。
    #
    # 見ている間は、決めようとしている向きの矢印を VR 空間へ出す。
    # コントローラーで向きを決めている間を除き、ダッシュボードを閉じたら矢印も消す。
    def aiming? : Bool
      @page.direction? && @overlay_tab.visible?
    end

    getter tab : String?
    getter guide_tab : String?
    getter scroll : Int32
    getter editing : String?

    # 主ループから繰り返し呼ぶ。
    def tick(now : Time::Instant = Time.instant) : Nil
      return if @canvas_failed
      # タブを作った拍は、作ったときに描いてあるので、ここで終える。
      had = @overlay_tab.active?
      return unless @overlay_tab.tick(now)
      return unless had

      acted = pointer(now)
      # 惰性で動いている欄は、入力が無い拍でも進める。
      acted = true if @scroller.glide(now)
      if acted
        # 押されたら、次の拍でも描き直す。押した結果は、この拍を抜けたあとに反映されることがある。
        draw
        @next_refresh = now
        return
      end

      return if now < @next_refresh
      @next_refresh = now + REFRESH_INTERVAL
      draw
    end

    # 押されたときに行うことを、名前から実行する。
    def act(action : String) : Nil
      place = {@page, @tab, @guide_tab, @scroll}
      # 何かを押したら、惰性で動いている欄は止める。
      @scroller.stop_glide
      perform(action)
      # ページ、タブ、枚のどれかが替わったら、中で送れる欄は先頭へ戻す。替えた先に同じ欄は無い。
      # 保存のように場所を替えない行動では、読んでいる位置を保つ。
      @scroller.reset unless place == {@page, @tab, @guide_tab, @scroll}
    end

    private def perform(action : String) : Nil
      # 戻る以外を押したら、保存していないことの知らせを消す。続けて 2 回押したときだけ変更を捨てる。
      warned = @close_warned
      @close_warned = false
      # ドライバの取り外しも同じで、続けて 2 回押したときだけ行う。
      remove_warned = @remove_warned
      @remove_warned = false
      apply_warned = @apply_warned
      @apply_warned = false

      case action
      when View::ACTION_OPEN_SETTINGS
        @page = Page::Settings
        @scroll = 0
      when View::ACTION_CLOSE_SETTINGS
        close_settings(warned)
      when View::ACTION_OPEN_GUIDE
        @page = Page::Guide
        @scroll = 0
      when View::ACTION_CLOSE_GUIDE
        @page = Page::Status
        @scroll = 0
      when View::ACTION_OPEN_DIRECTION
        @page = Page::Direction
        @scroll = 0
        # 開いたことは外へも伝える。決めようとする向きを、保存してある向きから始めるためである。
        @press.call(action)
      when View::ACTION_CLOSE_DIRECTION
        # 保存していない向きは捨てる。次に開くと、保存してある向きから始まる。
        @page = Page::Status
        @scroll = 0
        # 閉じたことは外へも伝える。コントローラーで向きを決めている最中なら、そこでやめる。
        @press.call(action)
      when View::ACTION_OPEN_DRIVER
        @page = Page::Driver
        @scroll = 0
      when View::ACTION_CLOSE_DRIVER
        @page = Page::Status
        @scroll = 0
      when Presenter::ACTION_DRIVER_REMOVE
        if remove_warned
          @press.call(action)
        else
          @remove_warned = true
        end
      when View::ACTION_OPEN_UPDATE
        @page = Page::Update
        @scroll = 0
      when View::ACTION_CLOSE_UPDATE
        @page = Page::Status
        @scroll = 0
      when Presenter::ACTION_UPDATE_APPLY
        if apply_warned
          @press.call(action)
        else
          @apply_warned = true
        end
      when Presenter::ACTION_AIM_SAVE
        # 保存の結末は状態のページの 1 行へ出るので、保存を頼んだら状態のページへ戻る。
        @press.call(action)
        @page = Page::Status
        @scroll = 0
      else
        if line = OvrOverlaykit::Action.parse_inner(action)
          @scroller.position = line
        elsif name = OvrOverlaykit::Action.parse_tab(action)
          if @page.guide?
            @guide_tab = name
          else
            @tab = name
          end
          @scroll = 0
        elsif sheet = OvrOverlaykit::Action.parse_scroll(action)
          @scroll = sheet
        elsif key = OvrOverlaykit::Action.parse_edit(action)
          edit(key)
        elsif change = OvrOverlaykit::Action.parse_set(action)
          @change.call(change[0], change[1])
        else
          # 残りは状態のページのボタンである。何をするかは外が決める。
          @press.call(action)
        end
      end
    end

    # 設定のページから戻る。
    #
    # 保存していない変更があれば、いちどは知らせるだけにする。
    # 知らせたあとにもういちど押されたら、変更を捨てて戻る。
    private def close_settings(warned : Bool) : Nil
      dirty = @snapshot.call.settings_bar.dirty
      if dirty && !warned
        @close_warned = true
        return
      end

      @change.call(SETTINGS_DISCARD, 0) if dirty
      @page = Page::Status
      @scroll = 0
    end

    # 項目の欄を打つために、キーボードを出す。
    #
    # 最初から入れておく文字は、いま描いてある画面の項目から取る。利用者が見て押した値と同じにするためである。
    private def edit(key : String) : Nil
      handle = @overlay_tab.handle
      return unless handle

      setting = (@drawn || @snapshot.call).settings.each.flat_map(&.settings.each).find do |candidate|
        candidate.key == key && !candidate.edit.nil?
      end
      text = setting.try(&.edit)
      return unless setting && text

      if @repository.show_keyboard(handle, setting.label, text, setting.multiline)
        @editing = key
      else
        Log.warn { "キーボードを出せなかった: #{key}" }
      end
    end

    # 押された位置と打たれた文字を読み、処理を行う。何か処理したら真を返す。
    private def pointer(now : Time::Instant) : Bool
      handle = @overlay_tab.handle
      return false unless handle

      acted = false
      input = @repository.input(handle, View::HEIGHT)
      if typed = input.typed
        @editing.try { |key| @input.call(key, typed) }
        @editing = nil
        acted = true
      end
      # 完了を押さずに閉じたときは、何も変えない。
      @editing = nil if input.keyboard_closed

      input.pointer.each do |event|
        acted = true if point(event, now)
      end
      # スティックやタッチパッドで送った量は、いま描いてある欄へ渡す。欄が出ていない画面では何も起きない。
      acted = true if @scroller.scroll(input.scroll)
      acted
    end

    # レーザーの動き 1 つを処理する。画面が変わるなら真を返す。
    #
    # 中で送れる欄の上でトリガーを引くと、欄を掴む。掴んでいる間の動きと、離したあとの惰性は Scroller が進める。
    # 掴んでいて離したときは、離した位置のボタンを押さない。欄を送るつもりで動かした先に、たまたまボタンがあるだけである。
    private def point(event : PointerEvent, now : Time::Instant) : Bool
      case event.kind
      in .press?
        @scroller.press(event.x, event.y, now)
      in .move?
        @scroller.move(event.y, now)
      in .leave?
        @scroller.leave
        false
      in .release?
        moved = @scroller.release(event.y, now)
        return moved unless moved.nil?

        hit = Hit.find(@hits, event.x, event.y)
        return false unless hit

        act(hit.action)
        true
      end
    end

    def stop : Nil
      @overlay_tab.release
    end

    # タブを作った直後に、画面を最初の状態へ戻し、操作とアイコンを用意して描く。
    private def prepare(handle : UInt64) : Nil
      @drawn = nil
      @page = Page::Status
      @tab = nil
      @guide_tab = nil
      @scroll = 0
      @scroller.reset
      @scroller.forget
      @editing = nil
      @close_warned = false
      @remove_warned = false
      @apply_warned = false
      # 押せなくても画面は見られるので、失敗しても先へ進む。
      unless @repository.enable_pointer(handle, View::WIDTH, View::HEIGHT)
        Log.warn { "ダッシュボードをレーザーで操作できるようにできなかった" }
      end
      draw_icon
      draw
    end

    # タブのアイコンを描いて渡す。タブを作るたびに 1 回だけ行う。
    # 渡せなくてもタブは使えるので、失敗しても先へ進む。
    private def draw_icon : Nil
      canvas = @icon_canvas.call
      return unless canvas

      Icon.render(canvas, @icon_inverted)
      unless @repository.set_thumbnail(canvas.rgba, canvas.pixel_width, canvas.pixel_height)
        Log.warn { "ダッシュボードのタブのアイコンを渡せなかった" }
      end
    end

    # 状態が変わっていれば描いて渡す。
    #
    # 見えていない間も渡す。開いた瞬間に古い画面を見せないためである。
    # 変わらない間は何も描かない。
    private def draw : Nil
      handle = @overlay_tab.handle
      return unless handle

      snapshot = @snapshot.call
      notice = @close_warned ? @view.unsaved_notice : ""
      tab = @page.guide? ? @guide_tab : @tab
      unchanged = snapshot == @drawn && @page == @drawn_page && tab == @drawn_tab
      same_place = @scroll == @drawn_scroll && @scroller.position == @drawn_inner
      # 2 回押して行う操作は、ページごとに 1 つだけである。どちらを押したあとかは、開いているページで決まる。
      confirm = @remove_warned || @apply_warned
      return if unchanged && same_place && notice == @drawn_notice && confirm == @drawn_confirm

      canvas = @canvas.call
      unless canvas
        # 描画先を作れない。繰り返しても変わらないので、以後は何もしない。
        Log.error { "ダッシュボードの描画先を作れなかったため、タブを止める" }
        @canvas_failed = true
        @overlay_tab.release
        return
      end

      hits = @view.render(canvas, snapshot, @page, tab, @scroll, notice, @scroller.position, confirm)
      # 欄の終わりを越えて頼んだ位置は、実際に出した位置へ合わせる。合わせないと、戻すときに越えた分だけ余計に押すことになる。
      @scroller.sync
      if @repository.set_raw(handle, canvas.rgba, canvas.pixel_width, canvas.pixel_height)
        # 押せる場所は、画面を渡せたときだけ差し替える。
        # 渡せなかった間は前の画面が出たままなので、押された位置もその画面の場所と突き合わせる。
        @hits = hits
        @drawn = snapshot
        @drawn_page = @page
        @drawn_tab = tab
        @drawn_scroll = @scroll
        @drawn_inner = @scroller.position
        @drawn_notice = notice
        @drawn_confirm = confirm
      end
    end

    # タブが使えなくなったら、前のタブに合わせて持っていたものを捨てる。
    private def forget : Nil
      @drawn = nil
      @scroller.forget
      @hits.clear
    end
  end
end
