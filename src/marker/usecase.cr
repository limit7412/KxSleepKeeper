require "log"
require "./image"
require "./models"
require "./repository"

module Marker
  # 固定した向きを示す矢印を、体の上に数秒だけ出す。
  #
  # 置く場所は、出す時点の腰と足の位置から 1 回だけ決める。
  # 出している間に体が動いても追わない。見せたいのは固定した向きであり、それは動かない。
  class Usecase
    Log = ::Log.for("marker")

    # 消える前に薄くしていく長さ。
    FADE = 1.second

    # 矢印の長さ（メートル）。寝た姿勢で足の方を見たときに、視界の端でも分かる大きさにする。
    LENGTH = 1.2
    # 体のどれだけ上に置くか（メートル）。
    # 体の下の床に置いていた版では、仰向けの利用者が矢印のあることに気づかなかった。
    LIFT = 0.4
    # 板の中心から頭への向きの、矢印に直交する成分がこれより短いと、表を真上へ向ける。
    MIN_NORMAL = 0.05
    # 2 点の水平距離がこれより短いと、向きを決めない。
    MIN_DISTANCE = 0.2

    # 出している間に、置き場所を取り直す間隔。
    FOLLOW_INTERVAL = 100.milliseconds

    # 光の線の長さ（メートル）と、出している間に出し直す間隔。
    BEAM_LENGTH  = 1.5
    BEAM_REFRESH = 1.second

    # 決めようとしている向きが変わったときに、置き直すまでに空ける間隔。
    TURN_INTERVAL = 30.milliseconds

    def initialize(@repository : Repository)
      @until = nil.as(Time::Instant?)
      @hips = [] of Int32
      @feet = [] of Int32
      @next_follow = nil.as(Time::Instant?)
      # 向きを決めている間の矢印を出しているか。出している間は、時間で消さない。
      @previewing = false
      @preview_heading = nil.as(Float64?)
      @next_turn = nil.as(Time::Instant?)
      @beaming = false
      @next_beam = nil.as(Time::Instant?)
    end

    def visible? : Bool
      !@until.nil? || @previewing
    end

    def previewing? : Bool
      @previewing
    end

    # 決めようとしている向きの矢印を出す。向きを決める画面を開いている間、主ループから繰り返し呼ぶ。
    #
    # heading はスタンディング空間での向き（ラジアン）で、+Z を 0、+X の側を正とする。
    # 矢印は腰から伸ばす。寝た姿勢のまま、矢印が体に沿うかを見て合わせるためである。
    # 体は動くので、向きが変わらなくても間隔を空けて置き直す。出せたかを返す。
    def preview(heading : Float64, hips : Array(Int32), feet : Array(Int32), now : Time::Instant = Time.instant) : Bool
      if @previewing
        # 向きがコントローラーで動かされている間も、置き直す回数は抑える。
        next_turn = @next_turn
        return true if next_turn && now < next_turn
        next_follow = @next_follow
        return true if heading == @preview_heading && next_follow && now < next_follow
      end

      placement = Usecase.place_along(@repository.body(hips, feet), heading)
      # 置けない間は、前の置き場所のままにする。
      return @previewing unless placement
      return false unless @repository.show(Image.arrow, Image::WIDTH, Image::HEIGHT, placement)

      @repository.fade(1.0)
      @until = nil
      @previewing = true
      @preview_heading = heading
      @next_follow = now + FOLLOW_INTERVAL
      @next_turn = now + TURN_INTERVAL
      true
    end

    # コントローラーの指す先を示す光の線を、出すか消す。向きをコントローラーで決めている間、主ループから繰り返し呼ぶ。
    #
    # 線はコントローラーに付けて出すので、位置を追う必要は無い。
    # コントローラーは後からつながることがあるので、出している間は間隔を空けて出し直す。
    def beam(on : Bool, now : Time::Instant = Time.instant) : Nil
      unless on
        return unless @beaming
        @beaming = false
        @repository.hide_beams
        return
      end

      next_beam = @next_beam
      return if @beaming && next_beam && now < next_beam
      @beaming = true
      @next_beam = now + BEAM_REFRESH
      @repository.show_beams(Image.beam, Image::BEAM_WIDTH, Image::BEAM_HEIGHT, BEAM_LENGTH)
    end

    # 向きを決めている間の矢印を消す。出していなければ何もしない。
    def end_preview : Nil
      return unless @previewing
      @previewing = false
      @preview_heading = nil
      @repository.hide
    end

    # 矢印を duration のあいだ出す。出せたかを返す。
    def show(hips : Array(Int32), feet : Array(Int32), duration : Time::Span, now : Time::Instant = Time.instant) : Bool
      return false unless duration > Time::Span.zero

      placement = Usecase.place(@repository.body(hips, feet))
      unless placement
        Log.info { "腰と足の位置から向きを決められないため、矢印を出さない" }
        return false
      end
      return false unless @repository.show(Image.arrow, Image::WIDTH, Image::HEIGHT, placement)

      # 向きを決めている間の矢印は、固定した向きの矢印で置き換える。
      @previewing = false
      @preview_heading = nil
      @repository.fade(1.0)
      @until = now + duration
      @hips = hips
      @feet = feet
      @next_follow = now + FOLLOW_INTERVAL
      true
    end

    def hide : Nil
      beam(false)
      return unless @until || @previewing
      @until = nil
      @previewing = false
      @preview_heading = nil
      @repository.hide
    end

    # 主ループから繰り返し呼ぶ。
    def step(now : Time::Instant = Time.instant) : Nil
      limit = @until
      return unless limit

      remaining = limit - now
      if remaining <= Time::Span.zero
        hide
        return
      end

      follow(now)
      if remaining < FADE
        @repository.fade(remaining / FADE)
      end
    end

    # 出している間、体の今の位置へ置き直す。
    #
    # 出した時点で読める姿勢は、固定の指示より前に SteamVR へ届いたものである。
    # 補正が掛かった状態で基準を取り直した場合、その姿勢はまだ前の基準で回っており、
    # 矢印が新しい基準と違う向きを指す。次の姿勢が届けば正しくなるので、追って置き直す。
    private def follow(now : Time::Instant) : Nil
      next_follow = @next_follow
      return if next_follow && now < next_follow
      @next_follow = now + FOLLOW_INTERVAL

      placement = Usecase.place(@repository.body(@hips, @feet))
      # 向きを決められない間は、前の置き場所のままにする。
      return unless placement
      @repository.show(Image.arrow, Image::WIDTH, Image::HEIGHT, placement)
    end

    # 体の位置から、板の置き方を決める。向きを決められなければ nil を返す。
    #
    # 矢印は腰から足へ向ける。足が無ければ、頭から腰への向きを腰から先へ伸ばす。
    def self.place(body : Body) : Placement?
      hips = body.hips
      return nil unless hips && hips.finite?

      feet = body.feet
      head = body.head
      from, to =
        if feet && feet.finite?
          {hips, feet}
        elsif head && head.finite?
          {head, hips}
        else
          return nil
        end

      distance = horizontal_distance(from, to)
      return nil unless distance >= MIN_DISTANCE
      plate(body, hips, (to.x - from.x) / distance, (to.z - from.z) / distance)
    end

    # 決めた向きに沿って、板の置き方を決める。体の位置が読めなければ nil を返す。
    #
    # 矢印は腰から heading の向きへ伸ばす。腰が無ければ頭から伸ばす。
    def self.place_along(body : Body, heading : Float64) : Placement?
      return nil unless heading.finite?

      hips = body.hips
      head = body.head
      origin = hips && hips.finite? ? hips : head
      return nil unless origin && origin.finite?

      plate(body, origin, Math.sin(heading), Math.cos(heading))
    end

    # origin から水平の向き (dx, dz) へ伸びる板を、体の上に浮かせて置く。
    #
    # 板の上（矢印の向く先）は水平のままにし、板の表は頭の方へ向ける。
    # 仰向けでは下から、横向きでは横から見ることになる。表を真上へ向けたままでは、寝ている目に板の裏か縁しか入らない。
    private def self.plate(body : Body, origin : Point, dx : Float64, dz : Float64) : Placement
      top = origin.y
      {body.hips, body.feet}.each do |point|
        top = Math.max(top, point.y) if point && point.finite?
      end
      cx = origin.x + dx * LENGTH / 2.0
      cy = top + LIFT
      cz = origin.z + dz * LENGTH / 2.0

      # 表の向きは、板の中心から頭への向きのうち、矢印の向きに直交する成分である。
      nx, ny, nz = 0.0, 1.0, 0.0
      head = body.head
      if head && head.finite?
        vx, vy, vz = head.x - cx, head.y - cy, head.z - cz
        along = vx * dx + vz * dz
        vx -= dx * along
        vz -= dz * along
        length = Math.sqrt(vx * vx + vy * vy + vz * vz)
        nx, ny, nz = vx / length, vy / length, vz / length if length >= MIN_NORMAL
      end

      # 列が板の右、上、表の向きで、右は「上 × 表」で決まる。
      rx = -dz * ny
      ry = dz * nx - dx * nz
      rz = dx * ny
      matrix = StaticArray[
        rx.to_f32, dx.to_f32, nx.to_f32, cx.to_f32,
        ry.to_f32, 0_f32, ny.to_f32, cy.to_f32,
        rz.to_f32, dz.to_f32, nz.to_f32, cz.to_f32,
      ]
      # 画像は縦が横の 3 倍である。幅で大きさを指定するので、長さから割り戻す。
      Placement.new(matrix, (LENGTH * Image::WIDTH / Image::HEIGHT).to_f32)
    end

    private def self.horizontal_distance(a : Point, b : Point) : Float64
      Math.hypot(b.x - a.x, b.z - a.z)
    end
  end
end
