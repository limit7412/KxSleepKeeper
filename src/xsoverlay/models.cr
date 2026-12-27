require "json"

# XSOverlay へ出す通知。
module XSOverlay
  # WebSocket API の送り主として名乗る名前。
  SENDER = "KxSleepKeeper"

  # XSOverlay の通知オブジェクト。
  struct Notification
    include JSON::Serializable

    # 表示する秒数、高さ、濃さ、音の大きさの既定値。
    TIMEOUT =   6.0
    HEIGHT  = 175.0
    OPACITY =   1.0
    VOLUME  =   0.7

    # 1 は通常の通知である。
    getter type : Int32 = 1
    getter title : String
    getter content : String
    getter timeout : Float64 = TIMEOUT
    getter height : Float64 = HEIGHT
    getter opacity : Float64 = OPACITY
    getter volume : Float64

    @[JSON::Field(key: "audioPath")]
    getter audio_path : String

    @[JSON::Field(key: "useBase64Icon")]
    getter use_base64_icon : Bool = false

    getter icon : String = "default"

    @[JSON::Field(key: "sourceApp")]
    getter source_app : String = SENDER

    # silent が真のときは音を鳴らさない。寝ている間に出ることのある通知に使う。
    def initialize(@title : String, @content : String, silent : Bool = false)
      @volume = silent ? 0.0 : VOLUME
      @audio_path = silent ? "" : "default"
    end
  end

  # WebSocket API のエンベロープ。
  struct Envelope
    include JSON::Serializable

    getter sender : String = SENDER
    getter target : String = "xsoverlay"
    getter command : String = "SendNotification"

    @[JSON::Field(key: "jsonData")]
    getter json_data : String

    @[JSON::Field(key: "rawData")]
    getter raw_data : String? = nil

    def initialize(notification : Notification)
      @json_data = notification.to_json
    end
  end
end
