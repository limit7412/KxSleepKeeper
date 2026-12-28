require "./models"

module Anchor
  # ドライバとの通信の形式。
  #
  # ドライバの側（driver/include/kxsk/protocol.hpp）が同じ並びを持つ。
  # 値はすべてリトルエンディアンで、詰め物は置かない。片方を変えたら、版の番号を上げて両方を変える。
  module Protocol
    PIPE_NAME = "\\\\.\\pipe\\KxSleepKeeperDriver"

    # 'K' 'X' 'S' 'K' をリトルエンディアンで読んだ値。
    MAGIC = 0x4B53584B_u32
    # 2: 固定の要求へ、基準にする向き（flags と reference）を足した。
    VERSION = 2_u32

    COMMAND_STATUS  = 0_u32
    COMMAND_ANCHOR  = 1_u32
    COMMAND_RELEASE = 2_u32

    RESULT_OK                  =   0_u32
    RESULT_BAD_REQUEST         =   1_u32
    RESULT_NO_HEAD             =   2_u32
    RESULT_NO_HIPS             =   3_u32
    RESULT_UNSUPPORTED_VERSION = 100_u32

    MAX_TARGETS   = 16
    REQUEST_SIZE  = 24 + MAX_TARGETS * 8 + 8
    RESPONSE_SIZE = 80 + MAX_TARGETS * 12

    AGE_NEVER = 0xFFFFFFFF_u32

    # 要求の flags のビット。reference の向きを基準にする。
    FLAG_HAS_REFERENCE = 1_u32

    FORMAT = IO::ByteFormat::LittleEndian

    def self.status_request : Bytes
      request(COMMAND_STATUS, 0_u32, 0, [] of Target, nil)
    end

    def self.release_request : Bytes
      request(COMMAND_RELEASE, 0_u32, 0, [] of Target, nil)
    end

    # targets が上限を超えた分は送らない。
    #
    # reference は基準にする向きである。生のトラッキング空間で、頭から足を見た水平の向きをラジアンで渡す。
    # 渡さなければ、ドライバは今の姿勢を基準にする。
    def self.anchor_request(mode : Mode, head : Int32, targets : Array(Target), reference : Float64? = nil) : Bytes
      request(COMMAND_ANCHOR, mode.value.to_u32, head, targets.first(MAX_TARGETS), reference)
    end

    private def self.request(
      command : UInt32, mode : UInt32, head : Int32, targets : Array(Target), reference : Float64?,
    ) : Bytes
      io = IO::Memory.new(REQUEST_SIZE)
      io.write_bytes(MAGIC, FORMAT)
      io.write_bytes(VERSION, FORMAT)
      io.write_bytes(command, FORMAT)
      io.write_bytes(mode, FORMAT)
      io.write_bytes(head, FORMAT)
      io.write_bytes(targets.size.to_u32, FORMAT)
      MAX_TARGETS.times do |i|
        target = targets[i]?
        io.write_bytes(target ? target.index : -1, FORMAT)
        io.write_bytes(target ? target.role.value.to_u32 : 0_u32, FORMAT)
      end
      io.write_bytes(reference ? FLAG_HAS_REFERENCE : 0_u32, FORMAT)
      io.write_bytes((reference || 0.0).to_f32, FORMAT)
      io.to_slice
    end

    # 応答を読む。長さか先頭の印が合わなければ nil を返す。
    #
    # 版の違う応答も、先頭の 3 つ（印、版、結果）は読める並びにしてある。
    # 版が違うときは残りを読まず、結果だけを入れて返す。
    def self.parse(bytes : Bytes) : DriverStatus?
      return nil if bytes.size < 12

      io = IO::Memory.new(bytes)
      return nil unless io.read_bytes(UInt32, FORMAT) == MAGIC
      version = io.read_bytes(UInt32, FORMAT)
      result = io.read_bytes(UInt32, FORMAT)
      return unsupported(result) unless version == VERSION
      return nil unless bytes.size == RESPONSE_SIZE

      state = DriverState.from_value?(io.read_bytes(UInt32, FORMAT)) || DriverState::Idle
      mode = Mode.from_value?(io.read_bytes(UInt32, FORMAT))
      hooks = io.read_bytes(UInt32, FORMAT)
      updates = io.read_bytes(UInt64, FORMAT)
      gain = io.read_bytes(Float32, FORMAT).to_f64
      stage1 = read_stage(io)
      stage2 = read_stage(io)
      head = io.read_bytes(Int32, FORMAT)
      head_age = age(io.read_bytes(UInt32, FORMAT))
      count = io.read_bytes(UInt32, FORMAT)
      devices = [] of DeviceStatus
      MAX_TARGETS.times do |i|
        index = io.read_bytes(Int32, FORMAT)
        role = Role.from_value?(io.read_bytes(UInt32, FORMAT))
        device_age = age(io.read_bytes(UInt32, FORMAT))
        devices << DeviceStatus.new(index, role, device_age) if i < count
      end

      DriverStatus.new(result, state, mode, hooks, updates, gain, stage1, stage2, head, head_age, devices)
    end

    # 版の違う相手の結果は、何であっても版の違いとして扱う。
    # 版が違えば要求の長さも違い、古いドライバはそれを「壊れた要求」と答える。
    # それをそのまま通すと、つながっているのに固定だけが失敗する、理由の分からない状態になる。
    private def self.unsupported(result : UInt32) : DriverStatus
      empty = Stage.new(0.0, 0.0, 0.0, 0.0)
      DriverStatus.new(
        RESULT_UNSUPPORTED_VERSION,
        DriverState::Idle, nil, 0_u32, 0_u64, 0.0, empty, empty, 0, nil, [] of DeviceStatus,
      )
    end

    private def self.read_stage(io : IO) : Stage
      Stage.new(
        io.read_bytes(Float32, FORMAT).to_f64,
        io.read_bytes(Float32, FORMAT).to_f64,
        io.read_bytes(Float32, FORMAT).to_f64,
        io.read_bytes(Float32, FORMAT).to_f64,
      )
    end

    private def self.age(value : UInt32) : UInt32?
      value == AGE_NEVER ? nil : value
    end
  end
end
