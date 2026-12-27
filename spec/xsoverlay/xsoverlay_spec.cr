require "../spec_helper"
require "http/server"
require "../../src/xsoverlay/repository"

describe XSOverlay::Notification do
  it "XSOverlay の通知オブジェクトの形で書き出す" do
    json = JSON.parse(XSOverlay::Notification.new("件名", "本文").to_json)
    json["type"].should eq(1)
    json["title"].should eq("件名")
    json["content"].should eq("本文")
    json["sourceApp"].should eq("KxSleepKeeper")
    json["useBase64Icon"].should eq(false)
    json["audioPath"].should eq("default")
    json["volume"].as_f.should be > 0.0
  end

  it "音を鳴らさない通知は、音の指定を空にして音量を 0 にする" do
    json = JSON.parse(XSOverlay::Notification.new("件名", "本文", silent: true).to_json)
    json["audioPath"].should eq("")
    json["volume"].should eq(0.0)
  end
end

describe XSOverlay::Envelope do
  it "通知オブジェクトを文字列にして jsonData へ入れる" do
    json = JSON.parse(XSOverlay::Envelope.new(XSOverlay::Notification.new("件名", "本文")).to_json)
    json["sender"].should eq("KxSleepKeeper")
    json["target"].should eq("xsoverlay")
    json["command"].should eq("SendNotification")
    JSON.parse(json["jsonData"].as_s)["title"].should eq("件名")
  end
end

describe XSOverlay::WebsocketRepository do
  it "つながっていない間は通知を出さず、偽を返す" do
    repository = XSOverlay::WebsocketRepository.new
    repository.notify(XSOverlay::Notification.new("件名", "本文")).should be_false
    repository.connected?.should be_false
  end

  it "接続先に client を付ける" do
    repository = XSOverlay::WebsocketRepository.new
    repository.configure(false, 42070)
    repository.endpoint.should eq("ws://127.0.0.1:42070/?client=KxSleepKeeper")
  end

  it "つながったら、通知をエンベロープに包んで送る" do
    received = Channel(String).new(1)
    client = nil.as(String?)
    handler = HTTP::WebSocketHandler.new do |socket, context|
      client = context.request.query_params["client"]?
      socket.on_message { |text| received.send(text) }
    end
    server = HTTP::Server.new([handler])
    address = server.bind_tcp("127.0.0.1", 0)
    spawn { server.listen }

    repository = XSOverlay::WebsocketRepository.new
    begin
      repository.configure(true, address.port)
      200.times do
        break if repository.connected?
        sleep 10.milliseconds
      end
      repository.connected?.should be_true
      repository.notify(XSOverlay::Notification.new("件名", "本文")).should be_true

      text = select
      when value = received.receive
        value
      when timeout(2.seconds)
        ""
      end
      JSON.parse(JSON.parse(text)["jsonData"].as_s)["content"].should eq("本文")
      client.should eq("KxSleepKeeper")
    ensure
      repository.stop
      server.close
    end
    repository.connected?.should be_false
  end
end
