require "../anchor/models"
require "../anchor/posture"

module Dashboard
  # 足の固定方向を決めている間の、まだ保存していない向きを持つ。
  #
  # 向きは度で持つ。スタンディング空間の +Z を 0、+X の側を正とし、-180 より大きく 180 以下に収める。
  # 向きは、コントローラーで指すか、画面のボタンで動かす。
  # 動かすたびに保存はしない。寝た姿勢で矢印を見ながら何度か動かし、合ったところで保存する。
  class Aim
    # 左右のボタン 1 回で回す角度（度）。
    STEP = 5.0

    def initialize(
      # 保存してある向き（度）。決めていなければ nil を返す。
      @saved : -> Float64?,
      # スタンディング空間での、いまの体の位置。
      @body : -> Anchor::Body,
    )
      @pending = nil.as(Float64?)
    end

    # 画面を開いたときに呼ぶ。保存してある向きから始め、無ければ今の体の向きから始める。
    def open : Nil
      @pending = @saved.call || body_degrees || 0.0
    end

    # 決めようとしている向き（度）。
    def degrees : Float64
      @pending || @saved.call || 0.0
    end

    # direction の向きへ 1 刻み回す。-1 で負の側、1 で正の側へ回す。
    def turn(direction : Int32) : Nil
      @pending = Aim.wrap(degrees + STEP * direction)
    end

    # コントローラーで指した向き（度）へ合わせる。1 度の刻みへ丸める。
    def point(degrees : Float64) : Nil
      return unless degrees.finite?
      @pending = Aim.wrap(degrees.round)
    end

    # 今の体の向き（頭から足、足が無ければ頭から腰）へ合わせる。向きを読めなければ偽を返す。
    def fit : Bool
      heading = body_degrees
      return false unless heading

      @pending = heading
      true
    end

    def can_fit? : Bool
      !body_degrees.nil?
    end

    # 保存してある向きへ戻す。
    def reset : Nil
      @pending = @saved.call || 0.0
    end

    # 保存してある向きと違うか。まだ決めていなければ、いつでも真にする。
    def dirty? : Bool
      saved = @saved.call
      saved.nil? || degrees != saved
    end

    def body : Anchor::Body
      @body.call
    end

    # 角度（度）を -180 より大きく 180 以下へ収める。
    def self.wrap(degrees : Float64) : Float64
      wrapped = degrees % 360.0
      wrapped -= 360.0 if wrapped > 180.0
      wrapped
    end

    # 今の体の向きを、1 度の刻みへ丸めて返す。
    private def body_degrees : Float64?
      heading = Anchor::Posture.heading(@body.call)
      return nil unless heading

      Aim.wrap((heading * 180.0 / Math::PI).round)
    end
  end
end
