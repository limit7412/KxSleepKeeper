// 足の向きのアンカーの計算と、通信の形式の単体テスト。
//
// テストの枠組みは使わない。確かめる対象はヘッダ 2 つで、依存を足すほどの量が無い。
#include <cmath>
#include <cstdio>
#include <cstring>

#include "kxsk/anchor_core.hpp"
#include "kxsk/protocol.hpp"

using namespace kxsk;

namespace {

int g_failures = 0;

#define CHECK(condition)                                                    \
  do {                                                                      \
    if (!(condition)) {                                                     \
      std::printf("FAILED %s:%d: %s\n", __FILE__, __LINE__, #condition);    \
      ++g_failures;                                                         \
    }                                                                       \
  } while (0)

bool close_to(double a, double b, double tolerance = 1e-9) { return std::fabs(a - b) <= tolerance; }

constexpr int kHead = 0;
constexpr int kHips = 5;
constexpr int kKnee = 6;
constexpr int kLeftFoot = 7;
constexpr int kRightFoot = 8;
constexpr int kChest = 9;

const Target kTargets[] = {
    {kHips, Role::Hips}, {kKnee, Role::Leg}, {kLeftFoot, Role::Foot}, {kRightFoot, Role::Foot}, {kChest, Role::Torso},
};
constexpr int kTargetCount = 5;

// 頭を原点に置き、+Z の向きへ仰向けに寝た体。angle だけ頭を軸に回し、leg だけ腰を軸に脚を回す。
struct Body {
  Vec3 head, chest, hips, knee, left, right;
};

Body lying(double angle, double leg = 0.0) {
  Body b;
  b.head = {0.0, 0.3, 0.0};
  const Quat turn = yaw_quat(angle);
  b.chest = b.head + rotate(turn, {0.0, 0.0, 0.3});
  b.hips = b.head + rotate(turn, {0.0, 0.0, 0.7});
  const Quat legs = yaw_quat(angle + leg);
  b.knee = b.hips + rotate(legs, {0.0, 0.0, 0.45});
  b.left = b.hips + rotate(legs, {0.1, 0.0, 0.9});
  b.right = b.hips + rotate(legs, {-0.1, 0.0, 0.9});
  return b;
}

void observe(AnchorCore& core, const Body& b, double now) {
  core.observe(kHead, b.head, true, now);
  core.observe(kChest, b.chest, true, now);
  core.observe(kHips, b.hips, true, now);
  core.observe(kKnee, b.knee, true, now);
  core.observe(kLeftFoot, b.left, true, now);
  core.observe(kRightFoot, b.right, true, now);
}

// 機器の位置へ補正を掛けた結果。機器は回転を持たず、位置だけを変換の平行移動に置く。
Vec3 corrected(AnchorCore& core, int index, Vec3 position, double now) {
  const Correction c = core.correction(static_cast<std::uint32_t>(index), now);
  if (!c.active) return position;
  return apply(c, Transform{Quat{}, position}).translation;
}

void test_math() {
  CHECK(close_to(wrap_angle(3.0 * kPi), kPi));
  CHECK(close_to(wrap_angle(-3.0 * kPi), kPi));
  CHECK(close_to(wrap_angle(0.5), 0.5));
  CHECK(close_to(wrap_angle(NAN), 0.0));

  // +Y 軸まわりの回転で、向きの角度が同じだけ増える。
  const Vec3 turned = rotate(yaw_quat(0.4), {0.0, 0.0, 1.0});
  CHECK(close_to(heading({}, turned), 0.4));

  CHECK(close_to(distance_weight(0.1), 0.0));
  CHECK(close_to(distance_weight(0.5), 1.0));
  CHECK(distance_weight(0.3) > 0.0 && distance_weight(0.3) < 1.0);

  const Transform t = rotate_about({Quat{}, {1.0, 2.0, 0.0}}, {1.0, 0.0, 1.0}, kPi);
  CHECK(close_to(t.translation.x, 1.0) && close_to(t.translation.y, 2.0) && close_to(t.translation.z, 2.0));
}

void test_anchor_needs_head_and_hips() {
  AnchorCore core;
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0) == AnchorError::NoHead);
  core.observe(kHead, {0.0, 0.3, 0.0}, true, 0.0);
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0) == AnchorError::NoHips);
  CHECK(core.state() == State::Idle);

  observe(core, lying(0.0), 0.0);
  CHECK(core.anchor(Mode::Off, kHead, kTargets, kTargetCount, 0.0) == AnchorError::BadRequest);
  CHECK(core.anchor(Mode::Direction, 64, kTargets, kTargetCount, 0.0) == AnchorError::BadRequest);
  const Target head_as_target[] = {{kHead, Role::Hips}};
  CHECK(core.anchor(Mode::Direction, kHead, head_as_target, 1, 0.0) == AnchorError::BadRequest);
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0) == AnchorError::None);
  CHECK(core.state() == State::Anchored);
}

void test_failed_anchor_keeps_previous() {
  AnchorCore core;
  observe(core, lying(0.0), 0.0);
  core.heartbeat(0.0);
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0) == AnchorError::None);
  const Target missing[] = {{20, Role::Hips}};
  CHECK(core.anchor(Mode::Direction, kHead, missing, 1, 0.1) == AnchorError::NoHips);
  CHECK(core.state() == State::Anchored);
  CHECK(core.role(kHips) == Role::Hips);
}

void test_direction_restores_body_swing() {
  AnchorCore core;
  observe(core, lying(0.0), 0.0);
  core.heartbeat(0.0);
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0) == AnchorError::None);

  // 固定した直後は何も動かさない。
  const Body still = lying(0.0);
  CHECK(close_to(corrected(core, kHips, still.hips, 0.0).x, still.hips.x));

  // 推定が頭を軸に 0.5 rad 振れても、補正後の体は固定した時点の位置へ戻る。
  const Body swung = lying(0.5);
  observe(core, swung, 0.1);
  const Body expected = lying(0.0);
  const Vec3 hips = corrected(core, kHips, swung.hips, 0.1);
  const Vec3 chest = corrected(core, kChest, swung.chest, 0.1);
  const Vec3 left = corrected(core, kLeftFoot, swung.left, 0.1);
  const Vec3 knee = corrected(core, kKnee, swung.knee, 0.1);
  CHECK(close_to(hips.x, expected.hips.x) && close_to(hips.z, expected.hips.z));
  CHECK(close_to(chest.x, expected.chest.x) && close_to(chest.z, expected.chest.z));
  CHECK(close_to(left.x, expected.left.x) && close_to(left.z, expected.left.z));
  CHECK(close_to(knee.x, expected.knee.x) && close_to(knee.z, expected.knee.z));
  // 高さは変えない。
  CHECK(close_to(hips.y, swung.hips.y));
  CHECK(close_to(core.stage1().correction, -0.5));
  CHECK(close_to(core.stage2().correction, 0.0));

  // 頭は補正しない。
  CHECK(!core.correction(kHead, 0.1).active);
}

// 向きを渡して固定すると、固定した時点の姿勢に関わらず、体がその向きへまっすぐに揃う。
void test_reference_aligns_body() {
  AnchorCore core;
  // 体が 0.4 rad、脚がさらに 0.3 rad 振れた状態で固定する。
  const Body swung = lying(0.4, 0.3);
  observe(core, swung, 0.0);
  core.heartbeat(0.0);
  const double reference = 0.0;
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0, &reference) == AnchorError::None);

  const Body expected = lying(0.0);
  const Vec3 hips = corrected(core, kHips, swung.hips, 0.0);
  const Vec3 left = corrected(core, kLeftFoot, swung.left, 0.0);
  const Vec3 knee = corrected(core, kKnee, swung.knee, 0.0);
  CHECK(close_to(hips.x, expected.hips.x) && close_to(hips.z, expected.hips.z));
  CHECK(close_to(left.x, expected.left.x) && close_to(left.z, expected.left.z));
  CHECK(close_to(knee.x, expected.knee.x) && close_to(knee.z, expected.knee.z));
  CHECK(close_to(core.stage1().reference, 0.0));
  CHECK(close_to(core.stage1().correction, -0.4));
  CHECK(close_to(core.stage2().correction, -0.3));

  // 別の向きを渡して固定し直すと、基準が替わる。
  const double turned = 1.0;
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0, &turned) == AnchorError::None);
  const Body rotated = lying(1.0);
  const Vec3 moved = corrected(core, kLeftFoot, swung.left, 0.0);
  CHECK(close_to(moved.x, rotated.left.x) && close_to(moved.z, rotated.left.z));

  // 数でない向きは受け付けず、前の固定を残す。
  const double broken = std::nan("");
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0, &broken) == AnchorError::BadRequest);
  CHECK(close_to(core.stage1().reference, 1.0));
}

// 足の位置が届く前に向きを渡して固定しても、足が届いた時点から足を揃える。
void test_reference_waits_for_feet() {
  AnchorCore core;
  const Body swung = lying(0.0, 0.3);
  core.observe(kHead, swung.head, true, 0.0);
  core.observe(kHips, swung.hips, true, 0.0);
  core.heartbeat(0.0);
  const double reference = 0.0;
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0, &reference) == AnchorError::None);
  CHECK(!core.correction(kLeftFoot, 0.0).second);

  observe(core, swung, 0.1);
  const Body expected = lying(0.0);
  const Vec3 left = corrected(core, kLeftFoot, swung.left, 0.1);
  CHECK(close_to(left.x, expected.left.x) && close_to(left.z, expected.left.z));
}

// Freeze は今の姿勢を保つ方式なので、向きを渡しても見ない。
void test_reference_is_ignored_by_freeze() {
  AnchorCore core;
  observe(core, lying(0.4), 0.0);
  core.heartbeat(0.0);
  const double reference = 0.0;
  CHECK(core.anchor(Mode::Freeze, kHead, kTargets, kTargetCount, 0.0, &reference) == AnchorError::None);
  const Correction c = core.correction(kHips, 0.0);
  CHECK(c.active && c.freeze);
}

void test_direction_restores_leg_swing() {
  AnchorCore core;
  observe(core, lying(0.0), 0.0);
  core.heartbeat(0.0);
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0) == AnchorError::None);

  // 体が 0.3 rad、脚がさらに腰を軸に -0.6 rad 振れる。
  const Body swung = lying(0.3, -0.6);
  observe(core, swung, 0.1);
  const Body expected = lying(0.0);
  const Vec3 hips = corrected(core, kHips, swung.hips, 0.1);
  const Vec3 left = corrected(core, kLeftFoot, swung.left, 0.1);
  const Vec3 right = corrected(core, kRightFoot, swung.right, 0.1);
  const Vec3 knee = corrected(core, kKnee, swung.knee, 0.1);
  CHECK(close_to(hips.x, expected.hips.x) && close_to(hips.z, expected.hips.z));
  CHECK(close_to(left.x, expected.left.x) && close_to(left.z, expected.left.z));
  CHECK(close_to(right.x, expected.right.x) && close_to(right.z, expected.right.z));
  CHECK(close_to(knee.x, expected.knee.x) && close_to(knee.z, expected.knee.z));
}

void test_direction_follows_translation() {
  AnchorCore core;
  observe(core, lying(0.0), 0.0);
  core.heartbeat(0.0);
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0) == AnchorError::None);

  // 体ごと横へずれただけなら、向きは変わっていないので何も足さない。
  Body moved = lying(0.0);
  const Vec3 shift{0.2, 0.05, -0.1};
  moved.head = moved.head + shift;
  moved.chest = moved.chest + shift;
  moved.hips = moved.hips + shift;
  moved.knee = moved.knee + shift;
  moved.left = moved.left + shift;
  moved.right = moved.right + shift;
  observe(core, moved, 0.1);
  const Vec3 left = corrected(core, kLeftFoot, moved.left, 0.1);
  CHECK(close_to(left.x, moved.left.x) && close_to(left.y, moved.left.y) && close_to(left.z, moved.left.z));
}

void test_standing_is_not_corrected() {
  AnchorCore core;
  observe(core, lying(0.0), 0.0);
  core.heartbeat(0.0);
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0) == AnchorError::None);

  // 起き上がって頭の真下に腰が来たら、頭から見た腰の向きは定まらない。補正を抜く。
  Body standing;
  standing.head = {0.0, 1.6, 0.0};
  standing.chest = {0.01, 1.3, 0.0};
  standing.hips = {0.02, 1.0, 0.03};
  standing.knee = {0.02, 0.5, 0.05};
  standing.left = {0.12, 0.05, 0.05};
  standing.right = {-0.08, 0.05, 0.05};
  observe(core, standing, 0.1);
  const Vec3 hips = corrected(core, kHips, standing.hips, 0.1);
  const Vec3 left = corrected(core, kLeftFoot, standing.left, 0.1);
  CHECK(close_to(hips.x, standing.hips.x) && close_to(hips.z, standing.hips.z));
  CHECK(close_to(left.x, standing.left.x) && close_to(left.z, standing.left.z));
  CHECK(close_to(core.stage1().weight, 0.0));
}

void test_stale_head_stops_correction() {
  AnchorCore core;
  observe(core, lying(0.0), 0.0);
  core.heartbeat(0.0);
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0) == AnchorError::None);

  // 頭の姿勢が途絶えたら、古い位置を軸に回し続けない。
  const Body swung = lying(0.5);
  const double later = kStaleSeconds + 0.5;
  core.heartbeat(later);
  core.observe(kHips, swung.hips, true, later);
  const Vec3 hips = corrected(core, kHips, swung.hips, later);
  CHECK(close_to(hips.x, swung.hips.x) && close_to(hips.z, swung.hips.z));
}

void test_release_fades_out() {
  AnchorCore core;
  observe(core, lying(0.0), 0.0);
  core.heartbeat(0.0);
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0) == AnchorError::None);

  const Body swung = lying(0.4);
  observe(core, swung, 1.0);
  core.correction(kHips, 1.0);
  CHECK(close_to(core.stage1().correction, -0.4));

  core.release(1.0);
  CHECK(core.state() == State::Releasing);
  const double half = 1.0 + kReleaseSeconds / 2.0;
  observe(core, swung, half);
  core.correction(kHips, half);
  CHECK(close_to(core.stage1().correction, -0.2, 1e-6));

  const double done = 1.0 + kReleaseSeconds + 0.01;
  observe(core, swung, done);
  CHECK(!core.correction(kHips, done).active);
  CHECK(core.state() == State::Idle);
  CHECK(core.role(kHips) == Role::None);
}

// 解除の途中で、足が跳ばないこと。
//
// 胴と脚が逆の向きへ大きくずれていると、2 段目の差が ±π の近くに来る。
// 解除の重みが 2 段目の回る向きを変えてしまうと、重みがわずかに動いただけで足が反対側へ跳ぶ。
void test_release_is_continuous() {
  AnchorCore core;
  observe(core, lying(0.0), 0.0);
  core.heartbeat(0.0);
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0) == AnchorError::None);

  const double degree = kPi / 180.0;
  const Body twisted = lying(100.0 * degree, -200.0 * degree);
  core.release(1.0);

  Vec3 previous;
  bool have_previous = false;
  const int steps = 200;
  for (int i = 0; i < steps; ++i) {
    const double now = 1.0 + kReleaseSeconds * i / steps;
    observe(core, twisted, now);
    const Vec3 foot = corrected(core, kLeftFoot, twisted.left, now);
    if (have_previous) {
      const double dx = foot.x - previous.x;
      const double dz = foot.z - previous.z;
      // 足は頭から 1.7 m ほどの所にある。1 刻みで動くのは、回転の 1/200 に見合う量までである。
      CHECK(std::sqrt(dx * dx + dz * dz) < 0.1);
    }
    previous = foot;
    have_previous = true;
  }
}

// 重みが半端な距離で、向きが基準の反対側をまたいでも、腰が跳ばないこと。
void test_partial_weight_is_continuous() {
  AnchorCore core;
  const double degree = kPi / 180.0;
  // 頭と腰の水平の距離を 0.30 m にする。重みは 0 と 1 の間になる。
  const auto body = [&](double angle) {
    Body b = lying(angle);
    b.hips = b.head + rotate(yaw_quat(angle), {0.0, 0.0, 0.3});
    return b;
  };
  observe(core, body(0.0), 0.0);
  core.heartbeat(0.0);
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0) == AnchorError::None);

  Vec3 previous;
  bool have_previous = false;
  for (int i = 0; i <= 40; ++i) {
    const double now = 0.01 * (i + 1);
    const Body b = body((170.0 + 0.5 * i) * degree);
    observe(core, b, now);
    core.heartbeat(now);
    const Vec3 hips = corrected(core, kHips, b.hips, now);
    CHECK(core.stage1().weight > 0.0 && core.stage1().weight < 1.0);
    if (have_previous) {
      const double dx = hips.x - previous.x;
      const double dz = hips.z - previous.z;
      CHECK(std::sqrt(dx * dx + dz * dz) < 0.02);
    }
    previous = hips;
    have_previous = true;
  }
}

// 重みが 1 のときは角度を畳み直すので、体が何周か回っても余計な回転が残らないこと。
void test_full_weight_does_not_accumulate_turns() {
  AnchorCore core;
  observe(core, lying(0.0), 0.0);
  core.heartbeat(0.0);
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0) == AnchorError::None);

  const double degree = kPi / 180.0;
  double now = 0.0;
  for (int i = 1; i <= 72; ++i) {
    now = 0.01 * i;
    observe(core, lying(10.0 * i * degree), now);
    core.heartbeat(now);
    core.correction(kHips, now);
  }
  // 2 周して元の向きへ戻った。補正は 0 でなければならない。
  CHECK(close_to(core.stage1().correction, 0.0, 1e-6));
  CHECK(close_to(core.stage2().correction, 0.0, 1e-6));
}

// 頭の位置は、追跡の基準点ではなく、頭までのずれを足した点で測ること。
void test_observed_position_includes_local_offset() {
  const Transform world_from_driver{yaw_quat(0.5), {1.0, 0.0, 2.0}};
  const Vec3 offset{0.0, 0.0, 0.1};
  // 頭の点を原点に保ったまま、機器を 90 度回す。基準点は頭のまわりを動く。
  const Quat before = yaw_quat(0.0);
  const Quat after = yaw_quat(kPi / 2.0);
  const Vec3 head{0.2, 1.5, -0.3};
  const Vec3 a = observed_position(world_from_driver, before, head - rotate(before, offset), offset);
  const Vec3 b = observed_position(world_from_driver, after, head - rotate(after, offset), offset);
  CHECK(close_to(a.x, b.x) && close_to(a.y, b.y) && close_to(a.z, b.z));
  const Vec3 expected = world_from_driver.translation + rotate(world_from_driver.rotation, head);
  CHECK(close_to(a.x, expected.x) && close_to(a.z, expected.z));
}

void test_watchdog_releases() {
  AnchorCore core;
  observe(core, lying(0.0), 0.0);
  core.heartbeat(0.0);
  CHECK(core.anchor(Mode::Direction, kHead, kTargets, kTargetCount, 0.0) == AnchorError::None);

  core.advance(kWatchdogSeconds - 0.1);
  CHECK(core.state() == State::Anchored);
  core.advance(kWatchdogSeconds + 0.1);
  CHECK(core.state() == State::Releasing);
  core.advance(kWatchdogSeconds + 0.2 + kReleaseSeconds);
  CHECK(core.state() == State::Idle);
}

void test_freeze() {
  AnchorCore core;
  observe(core, lying(0.0), 0.0);
  core.heartbeat(0.0);
  const std::uint64_t before = core.epoch();
  CHECK(core.anchor(Mode::Freeze, kHead, kTargets, kTargetCount, 0.0) == AnchorError::None);
  CHECK(core.epoch() == before + 1);

  const Correction c = core.correction(kHips, 0.1);
  CHECK(c.active && c.freeze && close_to(c.blend, 1.0));

  core.release(0.1);
  const Correction fading = core.correction(kHips, 0.1 + kReleaseSeconds / 2.0);
  CHECK(fading.active && fading.freeze && close_to(fading.blend, 0.5, 1e-6));

  const Transform frozen{Quat{}, {0.0, 0.0, 0.0}};
  const Transform live{yaw_quat(1.0), {2.0, 0.0, 0.0}};
  const Transform mixed = blend(frozen, live, 0.5);
  CHECK(close_to(mixed.translation.x, 1.0));
  CHECK(close_to(blend(frozen, live, 1.0).translation.x, 0.0));
  CHECK(close_to(blend(frozen, live, 0.0).translation.x, 2.0));
}

Request status_request() {
  Request request = {};
  request.magic = kMagic;
  request.version = kProtocolVersion;
  request.command = static_cast<std::uint32_t>(Command::Status);
  return request;
}

void test_protocol() {
  AnchorCore core;
  Response response;

  // 長さの合わない要求にも応答を返す。
  const unsigned char garbage[3] = {1, 2, 3};
  handle_request(core, garbage, sizeof(garbage), 0, 0.0, &response);
  CHECK(response.magic == kMagic && response.result == kResultBadRequest);

  Request request = status_request();
  request.version = kProtocolVersion + 1;
  handle_request(core, &request, sizeof(request), 0, 0.0, &response);
  CHECK(response.result == kResultUnsupportedVersion);

  // 版が違えば長さも違う。長さが合わなくても、版の違いとして答える。
  request = status_request();
  request.version = kProtocolVersion - 1;
  handle_request(core, &request, sizeof(request) - 8, 0, 0.0, &response);
  CHECK(response.result == kResultUnsupportedVersion);
  // 版が同じで長さが合わなければ、壊れた要求である。
  request = status_request();
  handle_request(core, &request, sizeof(request) - 8, 0, 0.0, &response);
  CHECK(response.result == kResultBadRequest);

  request = status_request();
  handle_request(core, &request, sizeof(request), kHookHost006, 0.0, &response);
  CHECK(response.result == kResultOk);
  CHECK(response.hooks == kHookHost006);
  CHECK(response.state == static_cast<std::uint32_t>(State::Idle));
  CHECK(response.head_age_ms == kAgeNever);

  observe(core, lying(0.0), 1.0);
  request.command = static_cast<std::uint32_t>(Command::Anchor);
  request.mode = static_cast<std::uint32_t>(Mode::Direction);
  request.head = kHead;
  request.count = kTargetCount;
  for (int i = 0; i < kTargetCount; ++i) {
    request.targets[i] = {kTargets[i].index, static_cast<std::uint32_t>(kTargets[i].role)};
  }
  handle_request(core, &request, sizeof(request), kHookHost006, 1.25, &response);
  CHECK(response.result == kResultOk);
  CHECK(response.state == static_cast<std::uint32_t>(State::Anchored));
  CHECK(response.mode == static_cast<std::uint32_t>(Mode::Direction));
  CHECK(response.count == kTargetCount);
  CHECK(response.devices[0].index == kHips && response.devices[0].role == static_cast<std::uint32_t>(Role::Hips));
  CHECK(response.devices[0].age_ms == 250);
  CHECK(response.head_age_ms == 250);
  CHECK(response.updates == 6);

  request.count = kMaxTargets + 1;
  handle_request(core, &request, sizeof(request), 0, 1.3, &response);
  CHECK(response.result == kResultBadRequest);
  CHECK(response.state == static_cast<std::uint32_t>(State::Anchored));

  // 向きを持つ要求は、その向きを基準にする。
  request.count = kTargetCount;
  request.flags = kRequestHasReference;
  request.reference = 0.75f;
  handle_request(core, &request, sizeof(request), 0, 1.35, &response);
  CHECK(response.result == kResultOk);
  CHECK(close_to(response.stage1.reference, 0.75, 1e-6));
  CHECK(close_to(response.stage2.reference, 0.75, 1e-6));

  request = status_request();
  request.command = static_cast<std::uint32_t>(Command::Release);
  handle_request(core, &request, sizeof(request), 0, 1.4, &response);
  CHECK(response.state == static_cast<std::uint32_t>(State::Releasing));

  request = status_request();
  request.command = 99;
  handle_request(core, &request, sizeof(request), 0, 1.5, &response);
  CHECK(response.result == kResultBadRequest);
}

}  // namespace

int main() {
  test_math();
  test_anchor_needs_head_and_hips();
  test_failed_anchor_keeps_previous();
  test_direction_restores_body_swing();
  test_direction_restores_leg_swing();
  test_reference_aligns_body();
  test_reference_waits_for_feet();
  test_reference_is_ignored_by_freeze();
  test_direction_follows_translation();
  test_standing_is_not_corrected();
  test_stale_head_stops_correction();
  test_release_fades_out();
  test_release_is_continuous();
  test_partial_weight_is_continuous();
  test_full_weight_does_not_accumulate_turns();
  test_observed_position_includes_local_offset();
  test_watchdog_releases();
  test_freeze();
  test_protocol();
  if (g_failures != 0) {
    std::printf("%d check(s) failed\n", g_failures);
    return 1;
  }
  std::printf("all checks passed\n");
  return 0;
}
