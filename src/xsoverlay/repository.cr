require "http/web_socket"
require "log"
require "uri"
require "./models"

module XSOverlay
  # 通知を XSOverlay へ出す境界。
  abstract class Repository
    # 出せたら真を返す。つながっていない間は出さずに偽を返す。
    abstract def notify(notification : Notification) : Bool
    abstract def connected? : Bool
    # 設定に合わせて、つなぐか切るかを決める。同じ設定で呼び直しても何も起こらない。
    abstract def configure(enabled : Bool, port : Int32) : Nil
    abstract def stop : Nil
  end

  # XSOverlay の WebSocket API へ送る実装。
  #
  # 接続の維持は専用のファイバに閉じ、notify は接続済みのときだけ送る。
  # 未接続の間の通知は溜めずに捨てる。XSOverlay が動いていないなら、後からまとめて出しても意味がない。
  class WebsocketRepository < Repository
    Log = ::Log.for("xsoverlay")

    # XSOverlay は同じ PC で動いているものだけを相手にする。
    HOST = "127.0.0.1"

    # 再接続の待ち時間。切断が続く間は最大値まで倍にしていく。
    BACKOFF_MIN = 1.second
    BACKOFF_MAX = 30.seconds

    # 接続が安定したとみなす長さ。
    # これより長く続いた接続が切れたときだけ、待ち時間を初期値へ戻す。
    STABLE_CONNECTION = 30.seconds

    getter? connected : Bool = false

    def initialize
      @socket = nil.as(HTTP::WebSocket?)
      @enabled = false
      @port = 0
      @backoff = BACKOFF_MIN
      @generation = 0
    end

    # client クエリパラメータが無いと XSOverlay が接続を拒むため、必ず付ける。
    def endpoint : String
      "ws://#{HOST}:#{@port}/?client=#{URI.encode_path_segment(SENDER)}"
    end

    def configure(enabled : Bool, port : Int32) : Nil
      return if enabled == @enabled && port == @port

      stop
      @enabled = enabled
      @port = port
      return unless enabled

      @backoff = BACKOFF_MIN
      generation = @generation
      spawn(name: "xsoverlay-websocket") { maintain_connection(generation) }
    end

    # 止めるたびに世代を進める。
    #
    # 再接続を待っているファイバは、その場では終わらせられない。
    # 古い世代のファイバは、次に目を覚ましたところで抜ける。
    def stop : Nil
      @enabled = false
      @generation += 1
      @connected = false
      socket = @socket
      @socket = nil
      socket.try(&.close) rescue nil
    end

    def notify(notification : Notification) : Bool
      socket = @socket
      return false unless @connected && socket

      socket.send(Envelope.new(notification).to_json)
      true
    rescue ex
      Log.warn(exception: ex) { "XSOverlay への送信に失敗した" }
      @connected = false
      false
    end

    # 切断を検知したら、待ち時間を延ばしながらつなぎ直す。
    private def maintain_connection(generation : Int32) : Nil
      until retired?(generation)
        connected_at = nil.as(Time::Instant?)
        was_connected = false
        begin
          socket = HTTP::WebSocket.new(URI.parse(endpoint))

          # 接続を張っている間に止められていることがある。
          # そのときの @socket はまだ nil で stop が閉じられないため、ここで閉じて抜ける。
          if retired?(generation)
            socket.close rescue nil
            break
          end

          @socket = socket
          @connected = true
          was_connected = true
          connected_at = Time.instant
          Log.info { "XSOverlay へ接続した: ポート #{@port}" }

          socket.on_close do |_code, _reason|
            @connected = false if @socket.same?(socket)
          end
          socket.run
        rescue ex
          Log.debug { "XSOverlay へ接続できない: #{ex.message}" }
        ensure
          # 止められたあとに始め直されていると、@socket は新しい世代の接続を指している。それには触らない。
          unless retired?(generation)
            @connected = false
            @socket = nil
          end
        end

        break if retired?(generation)

        # 受け入れた直後に切られる状態では、接続のたびに待ち時間を戻すと毎秒つなぎ直してしまう。
        # 一定時間続いた接続が切れたときだけ戻す。
        if (started = connected_at) && Time.instant - started >= STABLE_CONNECTION
          @backoff = BACKOFF_MIN
        end

        # 一度もつながらなかった試行は debug に留める。XSOverlay を使っていない環境で、ログを埋めないためである。
        if was_connected
          Log.info { "XSOverlay との接続が切れた。#{@backoff.total_seconds.to_i} 秒後に再接続する" }
        else
          Log.debug { "XSOverlay へ #{@backoff.total_seconds.to_i} 秒後に接続し直す" }
        end
        sleep @backoff
        break if retired?(generation)
        @backoff = {@backoff * 2, BACKOFF_MAX}.min
      end
    end

    # 止められたか、始め直されて自分が古い世代になったか。
    private def retired?(generation : Int32) : Bool
      !@enabled || @generation != generation
    end
  end
end
