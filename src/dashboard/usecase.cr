require "log"
require "./overlaykit"
require "./icon"
require "./models"
require "./view"

module Dashboard
  # ダッシュボードのタブを出し、状態が変わったら描き直す。
  #
  # SteamVR が動いていない間は何も出せない。間隔を空けてつなぎ直し、つながったらタブを作る。
  # どこで失敗しても高さの保護は続ける。この画面は見るためのもので、無くても補正は働く。
  #
  # SteamVR へ出す手段（repository）、描画先（canvas）、画面へ出す内容（snapshot）、
  # ボタンが押されたときの処理（press）は、どれも外から渡す。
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
      # ボタンが押されたことを伝える。ボタンの action を受け取る。
      # 行った結果は、次に snapshot が返す内容へ表れる。
      @press : Proc(String, Nil) = ->(_action : String) { },
      # タブのアイコンの地と印の色を入れ替えるか。プレリリースの版で真にする。
      @icon_inverted : Bool = false,
    )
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

    # 主ループから繰り返し呼ぶ。
    def tick(now : Time::Instant = Time.instant) : Nil
      return if @canvas_failed
      # タブを作った拍は、作ったときに描いてあるので、ここで終える。
      had = @overlay_tab.active?
      return unless @overlay_tab.tick(now)
      return unless had

      if pointer
        # 押されたら、次の拍でも描き直す。押した結果は、この拍を抜けたあとに反映されることがある。
        draw
        @next_refresh = now
        return
      end

      return if now < @next_refresh
      @next_refresh = now + REFRESH_INTERVAL
      draw
    end

    def stop : Nil
      @overlay_tab.release
    end

    # レーザーで押された位置を、直前に描いた画面の押せる場所と突き合わせる。何か押されたら真を返す。
    private def pointer : Bool
      handle = @overlay_tab.handle
      return false unless handle

      acted = false
      @repository.input(handle, View::HEIGHT).clicks.each do |click|
        hit = Hit.find(@hits, click.x, click.y)
        next unless hit

        @press.call(hit.action)
        acted = true
      end
      acted
    end

    # タブを作った直後に、操作とアイコンを用意して描く。
    private def prepare(handle : UInt64) : Nil
      @drawn = nil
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
      return if snapshot == @drawn

      canvas = @canvas.call
      unless canvas
        # 描画先を作れない。繰り返しても変わらないので、以後は何もしない。
        Log.error { "ダッシュボードの描画先を作れなかったため、タブを止める" }
        @canvas_failed = true
        @overlay_tab.release
        return
      end

      hits = @view.render(canvas, snapshot)
      if @repository.set_raw(handle, canvas.rgba, canvas.pixel_width, canvas.pixel_height)
        # 押せる場所は、画面を渡せたときだけ差し替える。
        # 渡せなかった間は前の画面が出たままなので、押された位置もその画面の場所と突き合わせる。
        @hits = hits
        @drawn = snapshot
      end
    end

    # タブが使えなくなったら、前のタブに合わせて持っていたものを捨てる。
    private def forget : Nil
      @drawn = nil
      @hits.clear
    end
  end
end
