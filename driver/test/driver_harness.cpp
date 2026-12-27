// ドライバの DLL を、vrserver の代わりをする小さな実行ファイルへ読み込んで動かす。
//
// 配布物ではない。単体テストでは確かめられない次の 3 つを、SteamVR なしで確かめる。
//
//   - vtable の差し替えが入り、ほかのドライバ役の呼び出しがこのドライバを通ること
//   - 名前付きパイプで指示を受け、状態を返すこと
//   - 終了のときに差し替えを元へ戻すこと
//
// ここで確かめられないのは、本物の vrserver が全ドライバへ同じ vtable の
// IVRServerDriverHost を渡しているかどうかである。それは実機でしか分からない。
#include <windows.h>

#include <cmath>
#include <cstdio>
#include <cstring>

#include <openvr_driver.h>

#include "kxsk/anchor_core.hpp"
#include "kxsk/protocol.hpp"

namespace {

int g_failures = 0;

#define CHECK(condition)                                                 \
  do {                                                                   \
    if (!(condition)) {                                                  \
      std::printf("FAILED %s:%d: %s\n", __FILE__, __LINE__, #condition); \
      ++g_failures;                                                      \
    }                                                                    \
  } while (0)

bool close_to(double a, double b, double tolerance = 1e-6) { return std::fabs(a - b) <= tolerance; }

// vrserver の IVRServerDriverHost の代わり。届いた姿勢を機器ごとに覚える。
class FakeHost : public vr::IVRServerDriverHost {
 public:
  vr::DriverPose_t received[kxsk::kMaxDevices] = {};
  int count = 0;

  bool TrackedDeviceAdded(const char*, vr::ETrackedDeviceClass, vr::ITrackedDeviceServerDriver*) override {
    return false;
  }
  void TrackedDevicePoseUpdated(uint32_t which, const vr::DriverPose_t& pose, uint32_t) override {
    if (which < static_cast<uint32_t>(kxsk::kMaxDevices)) received[which] = pose;
    ++count;
  }
  void VsyncEvent(double) override {}
  void VendorSpecificEvent(uint32_t, vr::EVREventType, const vr::VREvent_Data_t&, double) override {}
  bool IsExiting() override { return false; }
  bool PollNextEvent(vr::VREvent_t*, uint32_t) override { return false; }
  void GetRawTrackedDevicePoses(float, vr::TrackedDevicePose_t*, uint32_t) override {}
  void RequestRestart(const char*, const char*, const char*, const char*) override {}
  uint32_t GetFrameTimings(vr::Compositor_FrameTiming*, uint32_t) override { return 0; }
  void SetDisplayEyeToHead(uint32_t, const vr::HmdMatrix34_t&, const vr::HmdMatrix34_t&) override {}
  void SetDisplayProjectionRaw(uint32_t, const vr::HmdRect2_t&, const vr::HmdRect2_t&) override {}
  void SetRecommendedRenderTargetSize(uint32_t, uint32_t, uint32_t) override {}
};

class FakeLog : public vr::IVRDriverLog {
 public:
  void Log(const char* message) override { std::printf("[driver] %s", message); }
};

class FakeContext : public vr::IVRDriverContext {
 public:
  FakeHost host;
  FakeLog log;

  void* GetGenericInterface(const char* version, vr::EVRInitError* error) override {
    if (error != nullptr) *error = vr::VRInitError_None;
    // 2 つの版へ同じ実体を返す。vtable も同じになり、差し替えが二重に入らないことを確かめられる。
    if (std::strcmp(version, "IVRServerDriverHost_006") == 0) return static_cast<vr::IVRServerDriverHost*>(&host);
    if (std::strcmp(version, "IVRServerDriverHost_005") == 0) return static_cast<vr::IVRServerDriverHost*>(&host);
    if (std::strcmp(version, vr::IVRDriverLog_Version) == 0) return static_cast<vr::IVRDriverLog*>(&log);
    // OpenVR のヘッダの初期化（InitServer）は、設定、プロパティ、ドライバの管理、リソースの
    // 各インターフェースが取れなければ失敗を返す。vrserver はこれらを必ず返す。
    // ドライバはどれも呼ばないので、呼べない中身の、空でないポインタだけを返す。
    if (std::strcmp(version, vr::IVRSettings_Version) == 0 || std::strcmp(version, vr::IVRProperties_Version) == 0 ||
        std::strcmp(version, vr::IVRDriverManager_Version) == 0 ||
        std::strcmp(version, vr::IVRResources_Version) == 0) {
      return &unused;
    }
    if (error != nullptr) *error = vr::VRInitError_Init_InterfaceNotFound;
    return nullptr;
  }
  vr::DriverHandle_t GetDriverHandle() override { return 0; }

 private:
  // 呼ばれないインターフェースの代わりに返す場所。
  void* unused[4] = {};
};

// ほかのドライバが姿勢を送る呼び出しの代わり。
//
// 実体の型をコンパイラへ見せない。見せると仮想呼び出しが直接の呼び出しへ置き換わり、
// vtable を通らなくなって、差し替えを確かめられない。
vr::IVRServerDriverHost* volatile g_host = nullptr;

vr::DriverPose_t MakePose(kxsk::Vec3 position) {
  vr::DriverPose_t pose = {};
  pose.qWorldFromDriverRotation = {1.0, 0.0, 0.0, 0.0};
  pose.qDriverFromHeadRotation = {1.0, 0.0, 0.0, 0.0};
  pose.qRotation = {1.0, 0.0, 0.0, 0.0};
  pose.vecPosition[0] = position.x;
  pose.vecPosition[1] = position.y;
  pose.vecPosition[2] = position.z;
  pose.vecVelocity[0] = 0.25;
  pose.result = vr::TrackingResult_Running_OK;
  pose.poseIsValid = true;
  pose.deviceIsConnected = true;
  return pose;
}

void Send(uint32_t which, kxsk::Vec3 position) {
  vr::IVRServerDriverHost* host = g_host;
  host->TrackedDevicePoseUpdated(which, MakePose(position), sizeof(vr::DriverPose_t));
}

// 届いた姿勢の、世界での位置。
kxsk::Vec3 Received(const FakeHost& host, int which) {
  const vr::DriverPose_t& pose = host.received[which];
  const kxsk::Quat rotation{pose.qWorldFromDriverRotation.w, pose.qWorldFromDriverRotation.x,
                            pose.qWorldFromDriverRotation.y, pose.qWorldFromDriverRotation.z};
  const kxsk::Vec3 translation{pose.vecWorldFromDriverTranslation[0], pose.vecWorldFromDriverTranslation[1],
                               pose.vecWorldFromDriverTranslation[2]};
  return translation + kxsk::rotate(rotation, {pose.vecPosition[0], pose.vecPosition[1], pose.vecPosition[2]});
}

bool Call(const kxsk::Request& request, kxsk::Response* response) {
  DWORD read = 0;
  // ドライバのスレッドが接続を待ち始める前に呼ぶことがあるので、少し粘る。
  for (int attempt = 0; attempt < 50; ++attempt) {
    if (CallNamedPipeW(kxsk::kPipeName, const_cast<kxsk::Request*>(&request), sizeof(request), response,
                       sizeof(*response), &read, 1000)) {
      return read == sizeof(*response);
    }
    Sleep(100);
  }
  std::printf("CallNamedPipeW failed (%lu)\n", GetLastError());
  return false;
}

kxsk::Request MakeRequest(kxsk::Command command) {
  kxsk::Request request = {};
  request.magic = kxsk::kMagic;
  request.version = kxsk::kProtocolVersion;
  request.command = static_cast<std::uint32_t>(command);
  return request;
}

constexpr int kHead = 0;
constexpr int kHips = 5;
constexpr int kFoot = 6;
constexpr int kOther = 9;

// 頭を原点に置き、頭を軸に angle だけ回した体を送る。
void SendBody(double angle) {
  const kxsk::Vec3 head{0.0, 0.3, 0.0};
  const kxsk::Quat turn = kxsk::yaw_quat(angle);
  Send(kHead, head);
  Send(kHips, head + kxsk::rotate(turn, {0.0, 0.0, 0.7}));
  Send(kFoot, head + kxsk::rotate(turn, {0.0, 0.0, 1.6}));
  Send(kOther, {1.0, 1.0, 1.0});
}

}  // namespace

int main(int argc, char** argv) {
  if (argc < 2) {
    std::printf("usage: driver_harness <path to driver_kxsleepkeeper.dll>\n");
    return 2;
  }

  HMODULE module = LoadLibraryA(argv[1]);
  if (module == nullptr) {
    std::printf("LoadLibrary failed (%lu)\n", GetLastError());
    return 2;
  }
  using Factory = void* (*)(const char*, int*);
  const Factory factory = reinterpret_cast<Factory>(reinterpret_cast<void*>(GetProcAddress(module, "HmdDriverFactory")));
  if (factory == nullptr) {
    std::printf("HmdDriverFactory is not exported\n");
    return 2;
  }

  int code = 0;
  CHECK(factory("NoSuchInterface_001", &code) == nullptr);
  CHECK(code == vr::VRInitError_Init_InterfaceNotFound);
  auto* provider =
      static_cast<vr::IServerTrackedDeviceProvider*>(factory(vr::IServerTrackedDeviceProvider_Version, &code));
  CHECK(provider != nullptr);
  if (provider == nullptr) return 1;

  FakeContext context;
  g_host = &context.host;
  void** vtable = *reinterpret_cast<void***>(static_cast<vr::IVRServerDriverHost*>(&context.host));
  void* const original_slot = vtable[1];

  CHECK(provider->Init(&context) == vr::VRInitError_None);
  CHECK(vtable[1] != original_slot);

  // 固定していない間は、姿勢がそのまま届く。
  SendBody(0.0);
  CHECK(context.host.count == 4);
  CHECK(close_to(Received(context.host, kHips).z, 0.7));

  kxsk::Response response = {};
  CHECK(Call(MakeRequest(kxsk::Command::Status), &response));
  CHECK(response.magic == kxsk::kMagic);
  CHECK(response.result == kxsk::kResultOk);
  // 2 つの版が同じ vtable なので、差し替えは片方だけに入る。
  CHECK(response.hooks == kxsk::kHookHost006);
  CHECK(response.updates == 4);
  CHECK(response.state == static_cast<std::uint32_t>(kxsk::State::Idle));

  kxsk::Request anchor = MakeRequest(kxsk::Command::Anchor);
  anchor.mode = static_cast<std::uint32_t>(kxsk::Mode::Direction);
  anchor.head = kHead;
  anchor.count = 2;
  anchor.targets[0] = {kHips, static_cast<std::uint32_t>(kxsk::Role::Hips)};
  anchor.targets[1] = {kFoot, static_cast<std::uint32_t>(kxsk::Role::Foot)};
  CHECK(Call(anchor, &response));
  CHECK(response.result == kxsk::kResultOk);
  CHECK(response.state == static_cast<std::uint32_t>(kxsk::State::Anchored));
  CHECK(response.count == 2);

  // 推定が頭を軸に振れても、届く腰と足は固定した向きに残る。対象でない機器はそのまま届く。
  SendBody(0.6);
  CHECK(close_to(Received(context.host, kHips).x, 0.0) && close_to(Received(context.host, kHips).z, 0.7));
  CHECK(close_to(Received(context.host, kFoot).x, 0.0) && close_to(Received(context.host, kFoot).z, 1.6));
  CHECK(close_to(Received(context.host, kOther).x, 1.0) && close_to(Received(context.host, kOther).z, 1.0));
  CHECK(close_to(Received(context.host, kHead).x, 0.0));
  // 向きの補正では、ドライバの空間の値に触れない。
  CHECK(close_to(context.host.received[kHips].vecVelocity[0], 0.25));

  CHECK(Call(MakeRequest(kxsk::Command::Status), &response));
  CHECK(close_to(response.stage1.correction, -0.6));
  CHECK(response.devices[0].age_ms != kxsk::kAgeNever);

  // 完全固定では、振れた後の位置ではなく、固定してから最初に届いた位置が出続ける。
  anchor.mode = static_cast<std::uint32_t>(kxsk::Mode::Freeze);
  SendBody(0.0);
  CHECK(Call(anchor, &response));
  CHECK(response.mode == static_cast<std::uint32_t>(kxsk::Mode::Freeze));
  SendBody(0.0);
  SendBody(0.9);
  CHECK(close_to(Received(context.host, kFoot).x, 0.0) && close_to(Received(context.host, kFoot).z, 1.6));
  CHECK(close_to(context.host.received[kFoot].vecVelocity[0], 0.0));

  // 解除すると、少し置いて姿勢がそのまま届くようになる。
  CHECK(Call(MakeRequest(kxsk::Command::Release), &response));
  CHECK(response.state == static_cast<std::uint32_t>(kxsk::State::Releasing));
  Sleep(static_cast<DWORD>(kxsk::kReleaseSeconds * 1000.0) + 200);
  SendBody(0.9);
  CHECK(close_to(Received(context.host, kFoot).x, 1.6 * std::sin(0.9)));
  CHECK(Call(MakeRequest(kxsk::Command::Status), &response));
  CHECK(response.state == static_cast<std::uint32_t>(kxsk::State::Idle));

  // 大きさの違う姿勢には触れない。
  CHECK(Call(anchor, &response));
  {
    vr::IVRServerDriverHost* host = g_host;
    host->TrackedDevicePoseUpdated(kFoot, MakePose({5.0, 0.0, 5.0}), sizeof(vr::DriverPose_t) - 8);
  }
  CHECK(close_to(Received(context.host, kFoot).x, 5.0));

  provider->Cleanup();
  CHECK(vtable[1] == original_slot);
  // 外した後も、姿勢はそのまま届く。
  const int before = context.host.count;
  SendBody(0.3);
  CHECK(context.host.count == before + 4);

  if (g_failures != 0) {
    std::printf("%d check(s) failed\n", g_failures);
    return 1;
  }
  std::printf("all checks passed\n");
  return 0;
}
