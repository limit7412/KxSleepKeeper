require "./protocol"
require "./repository"

module Anchor
  {% if flag?(:windows) %}
    @[::Link("kernel32")]
    lib LibPipe
      fun call_named_pipe_w = CallNamedPipeW(
        name : UInt16*, in_buffer : Void*, in_size : UInt32,
        out_buffer : Void*, out_size : UInt32, bytes_read : UInt32*, timeout_ms : UInt32,
      ) : Int32
    end
  {% end %}

  # 名前付きパイプでドライバを呼ぶ DriverLink 実装。
  #
  # 要求のたびにつなぎ、応答を受け取って閉じる。つなぎっぱなしにしないのは、
  # SteamVR の再起動でドライバが入れ替わっても、こちらに覚えておく状態を残さないためである。
  # 要求と応答は 1 対 1 で、前の要求の応答を受け取るまで次を送らないので、順序は入れ替わらない。
  class PipeLink < DriverLink
    # パイプが別の要求で塞がっているときに待つ上限。
    # 相手は 1 つの要求を数マイクロ秒で返すので、塞がることはまず無い。
    BUSY_TIMEOUT_MS = 50_u32

    def call(request : Bytes) : Bytes?
      {% if flag?(:windows) %}
        response = Bytes.new(Protocol::RESPONSE_SIZE)
        read = 0_u32
        ok = LibPipe.call_named_pipe_w(
          Protocol::PIPE_NAME.to_utf16.to_unsafe,
          request.to_unsafe.as(Void*), request.size.to_u32,
          response.to_unsafe.as(Void*), response.size.to_u32,
          pointerof(read), BUSY_TIMEOUT_MS,
        )
        return nil if ok == 0
        response[0, read]
      {% else %}
        nil
      {% end %}
    end
  end
end
