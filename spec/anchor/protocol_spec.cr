require "../spec_helper"
require "../../src/anchor/protocol"

private def response(version = Anchor::Protocol::VERSION, result = 0_u32, &) : Bytes
  io = IO::Memory.new
  format = IO::ByteFormat::LittleEndian
  io.write_bytes(Anchor::Protocol::MAGIC, format)
  io.write_bytes(version, format)
  io.write_bytes(result, format)
  yield io, format
  io.to_slice
end

# ドライバが返す応答を、ドライバの側の構造体と同じ並びで組み立てる。
private def full_response(result = 0_u32) : Bytes
  response(result: result) do |io, format|
    io.write_bytes(1_u32, format) # state: Anchored
    io.write_bytes(1_u32, format) # mode: Direction
    io.write_bytes(1_u32, format) # hooks
    io.write_bytes(1234_u64, format)
    io.write_bytes(1.0_f32, format)
    {0.5_f32, 0.75_f32, -0.25_f32, 1.0_f32}.each { |value| io.write_bytes(value, format) }
    {1.5_f32, 1.25_f32, 0.125_f32, 0.5_f32}.each { |value| io.write_bytes(value, format) }
    io.write_bytes(0, format)
    io.write_bytes(12_u32, format)
    io.write_bytes(2_u32, format)
    io.write_bytes(5, format)
    io.write_bytes(2_u32, format)
    io.write_bytes(8_u32, format)
    io.write_bytes(7, format)
    io.write_bytes(4_u32, format)
    io.write_bytes(Anchor::Protocol::AGE_NEVER, format)
    (Anchor::Protocol::MAX_TARGETS - 2).times do
      io.write_bytes(0, format)
      io.write_bytes(0_u32, format)
      io.write_bytes(0_u32, format)
    end
  end
end

describe Anchor::Protocol do
  it "要求と応答の大きさが、ドライバの側の構造体と同じである" do
    # driver/include/kxsk/protocol.hpp の static_assert と同じ値。
    Anchor::Protocol::REQUEST_SIZE.should eq 160
    Anchor::Protocol::RESPONSE_SIZE.should eq 272
    Anchor::Protocol.status_request.size.should eq 160
    full_response.size.should eq 272
  end

  it "固定の要求へ、方式と頭の番号と対象を順に詰める" do
    targets = [Anchor::Target.new(5, Anchor::Role::Hips), Anchor::Target.new(7, Anchor::Role::Foot)]
    io = IO::Memory.new(Anchor::Protocol.anchor_request(Anchor::Mode::Freeze, 0, targets))
    format = IO::ByteFormat::LittleEndian

    io.read_bytes(UInt32, format).should eq 0x4B53584B_u32
    io.read_bytes(UInt32, format).should eq 2_u32
    io.read_bytes(UInt32, format).should eq Anchor::Protocol::COMMAND_ANCHOR
    io.read_bytes(UInt32, format).should eq 2_u32
    io.read_bytes(Int32, format).should eq 0
    io.read_bytes(UInt32, format).should eq 2_u32
    io.read_bytes(Int32, format).should eq 5
    io.read_bytes(UInt32, format).should eq 2_u32
    io.read_bytes(Int32, format).should eq 7
    io.read_bytes(UInt32, format).should eq 4_u32
    # 使わない枠は、機器の番号として成り立たない値で埋める。
    io.read_bytes(Int32, format).should eq -1
  end

  it "先頭の印が K X S K の並びになる" do
    String.new(Anchor::Protocol.status_request[0, 4]).should eq "KXSK"
  end

  it "上限を超えた対象は送らない" do
    targets = Array.new(20) { |i| Anchor::Target.new(i + 1, Anchor::Role::Foot) }
    request = Anchor::Protocol.anchor_request(Anchor::Mode::Direction, 0, targets)
    request.size.should eq 160
    IO::ByteFormat::LittleEndian.decode(UInt32, request[20, 4]).should eq 16_u32
  end

  it "応答を読む" do
    status = Anchor::Protocol.parse(full_response).not_nil!
    status.result.should eq 0_u32
    status.state.should eq Anchor::DriverState::Anchored
    status.mode.should eq Anchor::Mode::Direction
    status.hooks.should eq 1_u32
    status.updates.should eq 1234_u64
    status.stage1.correction.should eq -0.25
    status.stage2.reference.should eq 1.5
    status.head_age_ms.should eq 12_u32
    status.devices.size.should eq 2
    status.devices[0].should eq Anchor::DeviceStatus.new(5, Anchor::Role::Hips, 8_u32)
    status.devices[1].age_ms.should be_nil
  end

  it "印や長さの合わない応答は読まない" do
    Anchor::Protocol.parse(Bytes.new(272)).should be_nil
    Anchor::Protocol.parse(full_response[0, 100]).should be_nil
    Anchor::Protocol.parse(Bytes.new(3)).should be_nil
  end

  it "版の違う応答は、長さが違っても版の不一致として読む" do
    bytes = response(version: 3_u32, result: Anchor::Protocol::RESULT_UNSUPPORTED_VERSION) { |io, format| io.write_bytes(0_u32, format) }
    status = Anchor::Protocol.parse(bytes).not_nil!
    status.result.should eq Anchor::Protocol::RESULT_UNSUPPORTED_VERSION

    # 新しいドライバが、こちらの版を受け付けた場合でも、並びが違うので使わない。
    accepted = response(version: 3_u32) { |io, format| io.write_bytes(0_u32, format) }
    Anchor::Protocol.parse(accepted).not_nil!.result.should eq Anchor::Protocol::RESULT_UNSUPPORTED_VERSION

    # 版 1 のドライバは、長さの違う要求を「壊れた要求」と答える。それも版の不一致として読む。
    old = response(version: 1_u32, result: Anchor::Protocol::RESULT_BAD_REQUEST) { |io, format| io.write_bytes(0_u32, format) }
    Anchor::Protocol.parse(old).not_nil!.result.should eq Anchor::Protocol::RESULT_UNSUPPORTED_VERSION
  end

  it "固定の要求の末尾へ、基準にする向きを詰める" do
    targets = [Anchor::Target.new(5, Anchor::Role::Hips)]
    format = IO::ByteFormat::LittleEndian
    absent = Anchor::Protocol.anchor_request(Anchor::Mode::Direction, 0, targets)
    format.decode(UInt32, absent[152, 4]).should eq 0_u32

    given = Anchor::Protocol.anchor_request(Anchor::Mode::Direction, 0, targets, 0.75)
    format.decode(UInt32, given[152, 4]).should eq Anchor::Protocol::FLAG_HAS_REFERENCE
    format.decode(Float32, given[156, 4]).should eq 0.75_f32
  end
end
