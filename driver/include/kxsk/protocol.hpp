// 常駐アプリとドライバのあいだの通信の形式。
//
// 名前付きパイプの上で、要求 1 つに応答 1 つを返す。値はすべてリトルエンディアンで、詰め物は置かない。
// 常駐アプリの側（src/anchor/protocol.cr）が同じ並びを持つ。片方を変えたら、版の番号を上げて両方を変える。
#pragma once

#include <cstddef>
#include <cstdint>

#include "anchor_core.hpp"

namespace kxsk {

// パイプの名前。セッションの中だけで見える。
constexpr wchar_t kPipeName[] = L"\\\\.\\pipe\\KxSleepKeeperDriver";

// 'K' 'X' 'S' 'K' をリトルエンディアンで読んだ値。
constexpr std::uint32_t kMagic = 0x4B53584Bu;

// 形式の版。並びを変えたら上げる。
// 2: 固定の要求へ、基準にする向き（flags と reference）を足した。
constexpr std::uint32_t kProtocolVersion = 2;

enum class Command : std::uint32_t {
  // 状態を返すだけ。常駐アプリが動いている知らせを兼ねる。
  Status = 0,
  // 固定を始める。基準は今の姿勢か、要求が持つ向きである。
  Anchor = 1,
  // 固定を解く。
  Release = 2,
};

// 応答の result。0 から 3 は AnchorError と同じ値である。
constexpr std::uint32_t kResultOk = 0;
constexpr std::uint32_t kResultBadRequest = 1;
constexpr std::uint32_t kResultUnsupportedVersion = 100;

// 一度もフックを通っていない機器の経過時間。
constexpr std::uint32_t kAgeNever = 0xFFFFFFFFu;

// 要求の flags のビット。
// reference の向きを基準にする。立っていなければ、今の姿勢を基準にする。
constexpr std::uint32_t kRequestHasReference = 1u << 0;

// 応答の hooks のビット。
constexpr std::uint32_t kHookHost006 = 1u << 0;
constexpr std::uint32_t kHookHost005 = 1u << 1;

#pragma pack(push, 1)

struct WireTarget {
  std::int32_t index;
  std::uint32_t role;
};

struct Request {
  std::uint32_t magic;
  std::uint32_t version;
  std::uint32_t command;
  // Anchor のときだけ使う。
  std::uint32_t mode;
  std::int32_t head;
  std::uint32_t count;
  WireTarget targets[kMaxTargets];
  // Anchor のときだけ使う。
  std::uint32_t flags;
  // 基準にする向き。生のトラッキング空間で、頭から足を見た水平の向きである（heading と同じ測り方）。
  float reference;
};

struct WireStage {
  float reference;
  float current;
  float correction;
  float weight;
};

struct WireDevice {
  std::int32_t index;
  std::uint32_t role;
  // 最後にフックを通ってからのミリ秒。
  std::uint32_t age_ms;
};

struct Response {
  std::uint32_t magic;
  std::uint32_t version;
  std::uint32_t result;
  std::uint32_t state;
  std::uint32_t mode;
  // 差し替えに成功した関数。0 なら、姿勢が 1 つもフックを通らない。
  std::uint32_t hooks;
  // フックを通った姿勢の数。増えていなければ、フックが呼ばれていない。
  std::uint64_t updates;
  float gain;
  WireStage stage1;
  WireStage stage2;
  std::int32_t head;
  std::uint32_t head_age_ms;
  std::uint32_t count;
  WireDevice devices[kMaxTargets];
};

#pragma pack(pop)

static_assert(sizeof(Request) == 160, "Request の大きさが src/anchor/protocol.cr と合わない");
static_assert(sizeof(Response) == 272, "Response の大きさが src/anchor/protocol.cr と合わない");

inline std::uint32_t age_ms(double seconds) noexcept {
  if (seconds < 0.0) return kAgeNever;
  const double ms = seconds * 1000.0;
  return ms >= 4000000000.0 ? 4000000000u : static_cast<std::uint32_t>(ms);
}

// 要求 1 つを処理して応答を埋める。長さの合わない要求にも応答を返す。
//
// 呼び出し元は core への排他を取ってから呼ぶ。
inline void handle_request(AnchorCore& core, const void* data, std::size_t size, std::uint32_t hooks, double now,
                           Response* response) noexcept {
  *response = {};
  response->magic = kMagic;
  response->version = kProtocolVersion;
  response->hooks = hooks;

  // 先頭の 3 つ（印、版、命令）は、どの版でも同じ並びである。
  // 版の違う要求は長さも違うので、長さを見る前に版を読む。
  // 長さだけを見て「壊れた要求」と答えると、常駐アプリは版の違いを利用者へ伝えられない。
  Request request = {};
  bool readable = false;
  bool whole = false;
  if (data != nullptr && size >= 3 * sizeof(std::uint32_t)) {
    const unsigned char* bytes = static_cast<const unsigned char*>(data);
    unsigned char* out = reinterpret_cast<unsigned char*>(&request);
    const std::size_t length = size < sizeof(Request) ? size : sizeof(Request);
    for (std::size_t i = 0; i < length; ++i) out[i] = bytes[i];
    readable = request.magic == kMagic;
    whole = size == sizeof(Request);
  }

  if (!readable) {
    response->result = kResultBadRequest;
  } else if (request.version != kProtocolVersion) {
    // 版の違う相手の指示では何も動かさない。並びが違えば、役割や番号を読み違える。
    response->result = kResultUnsupportedVersion;
  } else if (!whole) {
    response->result = kResultBadRequest;
  } else {
    core.heartbeat(now);
    switch (static_cast<Command>(request.command)) {
      case Command::Status:
        break;
      case Command::Anchor: {
        if (request.count > static_cast<std::uint32_t>(kMaxTargets)) {
          response->result = kResultBadRequest;
          break;
        }
        Target targets[kMaxTargets];
        for (std::uint32_t i = 0; i < request.count; ++i) {
          targets[i].index = request.targets[i].index;
          targets[i].role = static_cast<Role>(request.targets[i].role);
        }
        const bool has_reference = (request.flags & kRequestHasReference) != 0;
        const double reference = static_cast<double>(request.reference);
        response->result = static_cast<std::uint32_t>(
            core.anchor(static_cast<Mode>(request.mode), request.head, targets, static_cast<int>(request.count), now,
                        has_reference ? &reference : nullptr));
        break;
      }
      case Command::Release:
        core.release(now);
        break;
      default:
        response->result = kResultBadRequest;
        break;
    }
  }

  core.advance(now);
  response->state = static_cast<std::uint32_t>(core.state());
  response->mode = static_cast<std::uint32_t>(core.mode());
  response->updates = core.updates();
  response->gain = static_cast<float>(core.gain(now));
  const Stage& s1 = core.stage1();
  const Stage& s2 = core.stage2();
  response->stage1 = {static_cast<float>(s1.reference), static_cast<float>(s1.current),
                      static_cast<float>(s1.correction), static_cast<float>(s1.weight)};
  response->stage2 = {static_cast<float>(s2.reference), static_cast<float>(s2.current),
                      static_cast<float>(s2.correction), static_cast<float>(s2.weight)};
  response->head = core.head();
  response->head_age_ms = age_ms(core.age(core.head(), now));
  std::uint32_t count = 0;
  for (int i = 0; i < kMaxDevices && count < static_cast<std::uint32_t>(kMaxTargets); ++i) {
    const Role role = core.role(static_cast<std::uint32_t>(i));
    if (role == Role::None) continue;
    response->devices[count] = {i, static_cast<std::uint32_t>(role), age_ms(core.age(i, now))};
    ++count;
  }
  response->count = count;
}

}  // namespace kxsk
