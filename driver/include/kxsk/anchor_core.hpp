// 足の向きのアンカーの計算。
//
// このヘッダは OpenVR にも Windows にも依存しない。
// vrserver の中でしか動かせないコードから計算だけを切り離し、Linux の単体テストで確かめるためである。
// 例外を投げず、メモリも確保しない。呼び出し元はフックの中であり、失敗すると SteamVR 全体が止まる。
//
// 座標は、vrserver がドライバから受け取る「生のトラッキング空間」で扱う。
// 上が +Y の右手系で、角度はラジアン、+Y 軸まわりの回転を正とする。
#pragma once

#include <cmath>
#include <cstdint>

namespace kxsk {

constexpr double kPi = 3.14159265358979323846;

// OpenVR の k_unMaxTrackedDeviceCount と同じ値。機器の番号はこの範囲に収まる。
constexpr int kMaxDevices = 64;

// 1 回の指示で扱う機器の上限。Standable が出すトラッカーは多くても 10 個に届かない。
constexpr int kMaxTargets = 16;

// 位置の更新がこの秒数だけ途絶えた機器は、向きの計算に使わない。
// 止まった機器の古い位置で回し続けると、ほかの機器だけが動いて体が崩れる。
constexpr double kStaleSeconds = 1.0;

// 解除のときに補正を抜く秒数。一度に抜くと、トラッカーが 1 フレームで跳ぶ。
constexpr double kReleaseSeconds = 0.5;

// 指示がこの秒数だけ来なければ、常駐アプリが止まったものとして解除する。
// アプリが落ちた後も固定が残ると、利用者には SteamVR を再起動する以外に外す手段が無い。
constexpr double kWatchdogSeconds = 10.0;

// 2 点の水平距離がこれより短いと、その 2 点から向きを決めない。
// 立っているときは頭の真下に腰があり、わずかな揺れで向きが大きく振れる。
constexpr double kNearMeters = 0.20;
// 水平距離がこれ以上あれば、向きをそのまま使う。あいだはなめらかにつなぐ。
constexpr double kFarMeters = 0.40;

struct Vec3 {
  double x = 0.0;
  double y = 0.0;
  double z = 0.0;
};

struct Quat {
  double w = 1.0;
  double x = 0.0;
  double y = 0.0;
  double z = 0.0;
};

inline Vec3 operator+(Vec3 a, Vec3 b) noexcept { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
inline Vec3 operator-(Vec3 a, Vec3 b) noexcept { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
inline Vec3 operator*(Vec3 a, double s) noexcept { return {a.x * s, a.y * s, a.z * s}; }

inline Quat multiply(Quat a, Quat b) noexcept {
  return {
      a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
      a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
      a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
      a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
  };
}

inline Vec3 rotate(Quat q, Vec3 v) noexcept {
  // v' = v + 2w(u × v) + 2u × (u × v)。u は四元数のベクトル部である。
  const Vec3 u{q.x, q.y, q.z};
  const Vec3 uv{u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x};
  const Vec3 uuv{u.y * uv.z - u.z * uv.y, u.z * uv.x - u.x * uv.z, u.x * uv.y - u.y * uv.x};
  return v + uv * (2.0 * q.w) + uuv * 2.0;
}

// +Y 軸まわりに angle だけ回す四元数。
inline Quat yaw_quat(double angle) noexcept {
  return {std::cos(angle * 0.5), 0.0, std::sin(angle * 0.5), 0.0};
}

inline Quat normalize(Quat q) noexcept {
  const double n = std::sqrt(q.w * q.w + q.x * q.x + q.y * q.y + q.z * q.z);
  if (!(n > 1e-12)) return {};
  return {q.w / n, q.x / n, q.y / n, q.z / n};
}

// 角度を (-π, π] へ畳む。
inline double wrap_angle(double angle) noexcept {
  if (!std::isfinite(angle)) return 0.0;
  angle = std::fmod(angle, 2.0 * kPi);
  if (angle > kPi) angle -= 2.0 * kPi;
  if (angle <= -kPi) angle += 2.0 * kPi;
  return angle;
}

// from から to を見た水平の向き。+Z を 0 とし、+Y 軸まわりの回転で増える。
inline double heading(Vec3 from, Vec3 to) noexcept { return std::atan2(to.x - from.x, to.z - from.z); }

inline double horizontal_distance(Vec3 a, Vec3 b) noexcept { return std::hypot(b.x - a.x, b.z - a.z); }

// 水平距離から、向きをどれだけ信じるかを 0 から 1 で返す。
inline double distance_weight(double distance) noexcept {
  if (!(distance > kNearMeters)) return 0.0;
  if (distance >= kFarMeters) return 1.0;
  const double t = (distance - kNearMeters) / (kFarMeters - kNearMeters);
  return t * t * (3.0 - 2.0 * t);
}

inline bool finite(Vec3 v) noexcept { return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z); }

// 機器から世界への剛体変換。world = rotation * local + translation。
struct Transform {
  Quat rotation;
  Vec3 translation;
};

// pivot を通る鉛直軸まわりに angle だけ回す操作を、変換の前に掛ける。
inline Transform rotate_about(Transform t, Vec3 pivot, double angle) noexcept {
  const Quat r = yaw_quat(angle);
  return {normalize(multiply(r, t.rotation)), pivot + rotate(r, t.translation - pivot)};
}

// 機器の、向きを測る点の世界での位置。
//
// ドライバが報告する位置は、IMU などの追跡の基準点のものである。HMD では、そこから頭までの
// ずれ（local_offset）が別に付く。基準点のままで測ると、頭を回しただけで基準点が弧を描いて動き、
// 体の向きが変わったものとして補正してしまう。
// world_from_driver はドライバの空間から世界への変換、rotation と position はドライバの空間での姿勢である。
inline Vec3 observed_position(Transform world_from_driver, Quat rotation, Vec3 position, Vec3 local_offset) noexcept {
  return world_from_driver.translation +
         rotate(world_from_driver.rotation, position + rotate(rotation, local_offset));
}

// 境目をまたいでも途切れない角度の差。
//
// wrap_angle の結果は ±π の境目で 2π 変わる。重みが 1 なら、どちら側も同じ回転なので何も起きない。
// 重みが 0 と 1 の間だと、重みを掛けた後の回転が境目の両側で食い違い、機器が跳ぶ。
// このため重みが半端な間は、前の値に近い側の表し方を選び続ける。
// 重みが 1 か 0 のときは -π から π へ畳み直す。そこでは畳んでも見た目が変わらず、
// 畳まずにいると、体が何周か回った後に周の数ぶんの余計な回転が残る。
inline double continuous_angle(double difference, double previous, bool has_previous, double scale) noexcept {
  if (!has_previous || scale >= 1.0 || scale <= 0.0) return wrap_angle(difference);
  return previous + wrap_angle(difference - previous);
}

// 固定の方式。
enum class Mode : std::uint32_t {
  // 固定しない。
  Off = 0,
  // 向きだけを固定する。位置と姿勢は元の推定に従う。
  Direction = 1,
  // 固定した時点の姿勢をそのまま保つ。
  Freeze = 2,
};

// 固定の対象になる機器の役割。
enum class Role : std::uint32_t {
  None = 0,
  // 胸。頭を軸に、腰と一緒に回す。
  Torso = 1,
  // 腰。頭から見た向きの基準になる。
  Hips = 2,
  // 膝。腰を軸に、足と一緒に回す。
  Leg = 3,
  // 足。腰から見た向きの基準になる。
  Foot = 4,
};

enum class State : std::uint32_t {
  Idle = 0,
  Anchored = 1,
  // 解除の途中。補正を少しずつ抜いている。
  Releasing = 2,
};

// 固定を始められなかった理由。
enum class AnchorError : std::uint32_t {
  None = 0,
  BadRequest = 1,
  // HMD の姿勢がまだフックを通っていないか、途絶えている。
  NoHead = 2,
  // 腰のトラッカーの姿勢がフックを通っていないか、途絶えている。
  NoHips = 3,
};

struct Target {
  std::int32_t index = -1;
  Role role = Role::None;
};

// フックを通った機器 1 つの、補正前の姿勢。
struct Observation {
  Vec3 position;
  double at = 0.0;
  bool seen = false;
  bool valid = false;
};

// 向きの補正 1 段の状態。確認とログのために外へ出す。
struct Stage {
  // 固定した時点の向き。
  double reference = 0.0;
  // 今の推定の向き（補正前）。
  double current = 0.0;
  // 実際に掛けている回転。
  double correction = 0.0;
  double weight = 0.0;
};

// 機器 1 つへ掛ける補正。
struct Correction {
  bool active = false;
  // Freeze のときに真。呼び出し側が覚えた姿勢と blend を使う。
  bool freeze = false;
  // Freeze で、覚えた姿勢をどれだけ出すか。解除の途中で 1 から 0 へ下がる。
  double blend = 0.0;
  // Direction のときの 1 段目。頭を軸に回す。
  Vec3 pivot1;
  double angle1 = 0.0;
  // 2 段目。補正後の腰を軸に回す。膝と足だけに掛ける。
  bool second = false;
  Vec3 pivot2;
  double angle2 = 0.0;
};

class AnchorCore {
 public:
  // フックを通った姿勢を記録する。position は補正前の、世界での位置である。
  void observe(std::uint32_t index, Vec3 position, bool valid, double now) noexcept {
    if (index >= static_cast<std::uint32_t>(kMaxDevices)) return;
    Observation& o = observations_[index];
    o.seen = true;
    o.at = now;
    o.valid = valid && finite(position);
    if (o.valid) o.position = position;
    ++updates_;
  }

  // 常駐アプリから指示が来たことを記録する。途絶えたら解除するために使う。
  void heartbeat(double now) noexcept { last_request_ = now; }

  // 固定を始める。
  //
  // reference を渡さなければ、今の姿勢を基準にする。
  // 渡すと、その向き（頭から足を見た水平の向き）を 2 段とも基準にする。体をその向きへまっすぐに伸ばした形である。
  // 寝返りの途中で固定しても、あらかじめ決めた向きへ揃う。
  // Freeze は今の姿勢を保つ方式なので、reference を見ない。
  AnchorError anchor(Mode mode, std::int32_t head, const Target* targets, int count, double now,
                     const double* reference = nullptr) noexcept {
    if (mode != Mode::Direction && mode != Mode::Freeze) return AnchorError::BadRequest;
    if (reference != nullptr && !std::isfinite(*reference)) return AnchorError::BadRequest;
    if (count < 0 || count > kMaxTargets || (count > 0 && targets == nullptr)) return AnchorError::BadRequest;
    if (!in_range(head)) return AnchorError::BadRequest;

    Role roles[kMaxDevices] = {};
    for (int i = 0; i < count; ++i) {
      if (!in_range(targets[i].index) || targets[i].index == head) return AnchorError::BadRequest;
      if (targets[i].role == Role::None || static_cast<std::uint32_t>(targets[i].role) > 4u) return AnchorError::BadRequest;
      roles[targets[i].index] = targets[i].role;
    }

    // 基準を取る前に、差し替える先の役割で位置を確かめる。
    // 取れなければ今の固定をそのまま残す。失敗した指示で固定が外れるのは、利用者の意図と逆である。
    Vec3 head_position;
    if (!fresh(head, now, &head_position)) return AnchorError::NoHead;
    Vec3 hips;
    if (!centroid(roles, Role::Hips, now, &hips)) return AnchorError::NoHips;

    for (int i = 0; i < kMaxDevices; ++i) roles_[i] = roles[i];
    head_ = head;
    mode_ = mode;
    state_ = State::Anchored;
    stage1_ = {};
    stage2_ = {};
    has_offset1_ = false;
    has_offset2_ = false;
    if (reference != nullptr && mode == Mode::Direction) {
      stage1_.reference = wrap_angle(*reference);
      // 足の位置がまだ届いていなくても、向きは決まっている。足が届いた時点から 2 段目が働く。
      has_reference2_ = false;
      for (int i = 0; i < kMaxDevices; ++i) has_reference2_ = has_reference2_ || roles_[i] == Role::Foot;
      stage2_.reference = stage1_.reference;
    } else {
      stage1_.reference = heading(head_position, hips);
      Vec3 feet;
      has_reference2_ = centroid(roles_, Role::Foot, now, &feet);
      if (has_reference2_) stage2_.reference = heading(hips, feet);
    }
    ++epoch_;
    return AnchorError::None;
  }

  // 固定を解く。補正は kReleaseSeconds かけて抜く。
  void release(double now) noexcept {
    if (state_ != State::Anchored) return;
    state_ = State::Releasing;
    release_started_ = now;
  }

  // 機器 index へ掛ける補正を返す。
  //
  // フックから機器の姿勢が来るたびに呼ぶ。observe の後に呼ぶこと。
  Correction correction(std::uint32_t index, double now) noexcept {
    Correction c;
    advance(now);
    if (state_ == State::Idle) return c;
    if (index >= static_cast<std::uint32_t>(kMaxDevices)) return c;
    const Role role = roles_[index];
    if (role == Role::None) return c;

    const double gain = this->gain(now);
    if (mode_ == Mode::Freeze) {
      c.active = true;
      c.freeze = true;
      c.blend = gain;
      return c;
    }

    update_stages(now, gain);
    c.active = true;
    c.pivot1 = pivot1_;
    c.angle1 = stage1_.correction;
    if (role == Role::Leg || role == Role::Foot) {
      c.second = stage2_.weight > 0.0;
      c.pivot2 = pivot2_;
      c.angle2 = stage2_.correction;
    }
    return c;
  }

  // 固定を始めるたびに進む番号。
  //
  // Freeze で保つ姿勢は、フックの側が機器ごとに覚える。固定の指示の時点では、
  // 速度や基準の変換を含む姿勢の全体をここでは持っていないためである。
  // フックの側はこの番号を一緒に覚え、変わっていたら覚え直す。
  std::uint64_t epoch() const noexcept { return epoch_; }

  // 時間で決まる状態の移り変わりを進める。姿勢が 1 つも来ない間も、状態の問い合わせから呼ぶ。
  void advance(double now) noexcept {
    if (state_ == State::Anchored && now - last_request_ > kWatchdogSeconds) release(now);
    if (state_ == State::Releasing && now - release_started_ >= kReleaseSeconds) {
      state_ = State::Idle;
      mode_ = Mode::Off;
      for (int i = 0; i < kMaxDevices; ++i) roles_[i] = Role::None;
      stage1_ = {};
      stage2_ = {};
    }
  }

  State state() const noexcept { return state_; }
  Mode mode() const noexcept { return mode_; }
  const Stage& stage1() const noexcept { return stage1_; }
  const Stage& stage2() const noexcept { return stage2_; }
  std::uint64_t updates() const noexcept { return updates_; }
  std::int32_t head() const noexcept { return head_; }
  Role role(std::uint32_t index) const noexcept {
    return index < static_cast<std::uint32_t>(kMaxDevices) ? roles_[index] : Role::None;
  }

  double gain(double now) const noexcept {
    if (state_ == State::Anchored) return 1.0;
    if (state_ != State::Releasing) return 0.0;
    const double g = 1.0 - (now - release_started_) / kReleaseSeconds;
    return g < 0.0 ? 0.0 : (g > 1.0 ? 1.0 : g);
  }

  // 機器の姿勢が最後にフックを通ってからの秒数。一度も通っていなければ負の値を返す。
  double age(std::int32_t index, double now) const noexcept {
    if (!in_range(index) || !observations_[index].seen) return -1.0;
    const double a = now - observations_[index].at;
    return a < 0.0 ? 0.0 : a;
  }

 private:
  static bool in_range(std::int32_t index) noexcept { return index >= 0 && index < kMaxDevices; }

  bool fresh(std::int32_t index, double now, Vec3* out) const noexcept {
    if (!in_range(index)) return false;
    const Observation& o = observations_[index];
    if (!o.seen || !o.valid || now - o.at > kStaleSeconds) return false;
    *out = o.position;
    return true;
  }

  // 役割 role の機器のうち、位置が新しいものの重心。1 つも無ければ false を返す。
  bool centroid(const Role* roles, Role role, double now, Vec3* out) const noexcept {
    Vec3 sum;
    int count = 0;
    for (int i = 0; i < kMaxDevices; ++i) {
      if (roles[i] != role) continue;
      Vec3 p;
      if (!fresh(i, now, &p)) continue;
      sum = sum + p;
      ++count;
    }
    if (count == 0) return false;
    *out = sum * (1.0 / count);
    return true;
  }

  void update_stages(double now, double gain) noexcept {
    stage1_.weight = 0.0;
    stage1_.correction = 0.0;
    stage2_.weight = 0.0;
    stage2_.correction = 0.0;

    Vec3 head_position;
    Vec3 hips;
    if (!fresh(head_, now, &head_position) || !centroid(roles_, Role::Hips, now, &hips)) return;

    // 1 段目。頭から見た腰の向きを、固定した時点の向きへ戻す。
    pivot1_ = head_position;
    stage1_.current = heading(head_position, hips);
    stage1_.weight = distance_weight(horizontal_distance(head_position, hips));
    // 解除の重み gain は、2 段とも角度を決めた後で掛ける。
    // gain を掛けた 1 段目から 2 段目を求めると、解除の途中で 2 段目の差が ±π の境目をまたぎ、
    // 回る向きが反転して足が跳ぶ。
    offset1_ = continuous_angle(stage1_.reference - stage1_.current, offset1_, has_offset1_, stage1_.weight * gain);
    has_offset1_ = true;
    const double full1 = offset1_ * stage1_.weight;
    stage1_.correction = full1 * gain;

    // 2 段目。腰から見た足の向きを、固定した時点の向きへ戻す。
    //
    // 1 段目は腰と足を同じ角度だけ回すので、補正後の腰から見た足の向きは、
    // 補正前の向きに 1 段目の角度を足したものになる。
    // 回す軸は、実際に掛かる（gain を掛けた後の）1 段目で動いた腰に置く。
    Vec3 feet;
    if (!has_reference2_ || !centroid(roles_, Role::Foot, now, &feet)) return;
    pivot2_ = head_position + rotate(yaw_quat(stage1_.correction), hips - head_position);
    stage2_.current = heading(hips, feet);
    stage2_.weight = distance_weight(horizontal_distance(hips, feet));
    offset2_ = continuous_angle(stage2_.reference - (stage2_.current + full1), offset2_, has_offset2_,
                                stage2_.weight * gain);
    has_offset2_ = true;
    stage2_.correction = offset2_ * stage2_.weight * gain;
  }

  Observation observations_[kMaxDevices] = {};
  Role roles_[kMaxDevices] = {};
  std::int32_t head_ = 0;
  Mode mode_ = Mode::Off;
  State state_ = State::Idle;
  Stage stage1_;
  Stage stage2_;
  // 重みを掛ける前の、各段の角度の差。境目をまたいでも途切れないように、前の値を持つ。
  double offset1_ = 0.0;
  double offset2_ = 0.0;
  bool has_offset1_ = false;
  bool has_offset2_ = false;
  bool has_reference2_ = false;
  Vec3 pivot1_;
  Vec3 pivot2_;
  double release_started_ = 0.0;
  double last_request_ = 0.0;
  std::uint64_t updates_ = 0;
  std::uint64_t epoch_ = 0;
};

// 補正を変換へ掛ける。Direction のときに使う。
inline Transform apply(const Correction& c, Transform world_from_driver) noexcept {
  Transform t = rotate_about(world_from_driver, c.pivot1, c.angle1);
  if (c.second) t = rotate_about(t, c.pivot2, c.angle2);
  return t;
}

// Freeze の解除の途中で、覚えた姿勢から今の姿勢へ移す。t が 1 なら覚えた姿勢、0 なら今の姿勢を返す。
inline Transform blend(Transform frozen, Transform live, double t) noexcept {
  if (t >= 1.0) return frozen;
  if (t <= 0.0) return live;
  // 四元数は q と -q が同じ回転を表す。近いほうの符号へ揃えてから混ぜる。
  Quat a = frozen.rotation;
  const Quat b = live.rotation;
  if (a.w * b.w + a.x * b.x + a.y * b.y + a.z * b.z < 0.0) a = {-a.w, -a.x, -a.y, -a.z};
  const double s = 1.0 - t;
  return {
      normalize({a.w * t + b.w * s, a.x * t + b.x * s, a.y * t + b.y * s, a.z * t + b.z * s}),
      frozen.translation * t + live.translation * s,
  };
}

}  // namespace kxsk
