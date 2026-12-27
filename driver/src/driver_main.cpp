// KxSleepKeeper の SteamVR ドライバ。
//
// vrserver.exe に読み込まれ、ほかのドライバが送る機器の姿勢を途中で書き換える。
// 機器は 1 つも追加しない。していることは次の 2 つである。
//
//   - IVRServerDriverHost::TrackedDevicePoseUpdated を差し替え、固定の対象の姿勢を補正する。
//   - 名前付きパイプで常駐アプリの指示を受ける。
//
// 判断は常駐アプリの側にあり、ここは指示された機器を指示された方式で補正するだけである。
// このコードの不具合は SteamVR 全体を止めるので、できることを少なく保つ。
#include <windows.h>

#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstring>

#include <openvr_driver.h>

#include "kxsk/anchor_core.hpp"
#include "kxsk/protocol.hpp"

namespace {

using kxsk::Quat;
using kxsk::Transform;
using kxsk::Vec3;

// vtable の中での TrackedDevicePoseUpdated の位置。
// IVRServerDriverHost_005 と 006 のどちらでも、TrackedDeviceAdded の次の 2 番目にある。
constexpr int kPoseUpdatedSlot = 1;

using PoseUpdated = void (*)(vr::IVRServerDriverHost*, uint32_t, const vr::DriverPose_t&, uint32_t);

// 差し替えた関数 1 つの記録。
struct VtableHook {
  void** slot = nullptr;
  PoseUpdated original = nullptr;
};

SRWLOCK g_lock = SRWLOCK_INIT;
kxsk::AnchorCore g_core;

// Freeze で保つ姿勢。固定してから最初に通った有効な姿勢を、機器ごとに覚える。
vr::DriverPose_t g_frozen[kxsk::kMaxDevices];
std::uint64_t g_frozen_epoch[kxsk::kMaxDevices];

VtableHook g_hook006;
VtableHook g_hook005;
std::atomic<std::uint32_t> g_hooks{0};

HANDLE g_pipe_thread = nullptr;
std::atomic<bool> g_stop{false};

void Log(const char* message) {
  if (vr::IVRDriverLog* log = vr::VRDriverLog()) log->Log(message);
}

double Now() {
  static LARGE_INTEGER frequency = [] {
    LARGE_INTEGER f;
    QueryPerformanceFrequency(&f);
    return f;
  }();
  LARGE_INTEGER counter;
  QueryPerformanceCounter(&counter);
  return static_cast<double>(counter.QuadPart) / static_cast<double>(frequency.QuadPart);
}

Quat ToQuat(const vr::HmdQuaternion_t& q) { return {q.w, q.x, q.y, q.z}; }
Vec3 ToVec(const double v[3]) { return {v[0], v[1], v[2]}; }

void FromQuat(Quat q, vr::HmdQuaternion_t* out) {
  out->w = q.w;
  out->x = q.x;
  out->y = q.y;
  out->z = q.z;
}

void FromVec(Vec3 v, double out[3]) {
  out[0] = v.x;
  out[1] = v.y;
  out[2] = v.z;
}

bool Finite(Quat q) { return std::isfinite(q.w) && std::isfinite(q.x) && std::isfinite(q.y) && std::isfinite(q.z); }

// 機器の基準点の、世界での姿勢。
Transform WorldPose(const vr::DriverPose_t& pose) {
  const Transform world_from_driver{ToQuat(pose.qWorldFromDriverRotation), ToVec(pose.vecWorldFromDriverTranslation)};
  return {
      kxsk::multiply(world_from_driver.rotation, ToQuat(pose.qRotation)),
      world_from_driver.translation + kxsk::rotate(world_from_driver.rotation, ToVec(pose.vecPosition)),
  };
}

// 姿勢を補正する。補正したら true を返し、out を埋める。
//
// 補正しない場合と、結果が数として成り立たない場合は false を返す。
// 呼び出し側は、そのときドライバが送った姿勢をそのまま渡す。
bool Adjust(uint32_t which, const vr::DriverPose_t& pose, vr::DriverPose_t* out) {
  const double now = Now();
  const bool valid = pose.poseIsValid && pose.deviceIsConnected;
  const Transform world_from_driver{ToQuat(pose.qWorldFromDriverRotation), ToVec(pose.vecWorldFromDriverTranslation)};
  const Transform live = WorldPose(pose);
  // 向きを測る点には、基準点から頭までのずれを含める。トラッカーではこのずれは 0 である。
  const Vec3 observed = kxsk::observed_position(world_from_driver, ToQuat(pose.qRotation), ToVec(pose.vecPosition),
                                                ToVec(pose.vecDriverFromHeadTranslation));

  AcquireSRWLockExclusive(&g_lock);
  g_core.observe(which, observed, valid, now);
  const kxsk::Correction correction = g_core.correction(which, now);
  bool adjusted = false;

  if (correction.active && which < static_cast<uint32_t>(kxsk::kMaxDevices)) {
    *out = pose;
    if (correction.freeze) {
      if (g_frozen_epoch[which] != g_core.epoch() && valid) {
        g_frozen[which] = pose;
        g_frozen_epoch[which] = g_core.epoch();
      }
      if (g_frozen_epoch[which] == g_core.epoch()) {
        const Transform held = kxsk::blend(WorldPose(g_frozen[which]), live, correction.blend);
        // 世界での姿勢をそのまま置く。動かさないので、速度と加速度は 0 にする。
        // 残すと、SteamVR が先の時刻の姿勢を予測するときに、止めたはずの機器が動く。
        FromQuat(Quat{}, &out->qWorldFromDriverRotation);
        FromVec(Vec3{}, out->vecWorldFromDriverTranslation);
        FromQuat(held.rotation, &out->qRotation);
        FromVec(held.translation, out->vecPosition);
        FromVec(Vec3{}, out->vecVelocity);
        FromVec(Vec3{}, out->vecAcceleration);
        FromVec(Vec3{}, out->vecAngularVelocity);
        FromVec(Vec3{}, out->vecAngularAcceleration);
        adjusted = Finite(held.rotation) && kxsk::finite(held.translation);
      }
    } else {
      // 向きの補正は、ドライバの空間から世界への変換に掛ける。
      // 位置、速度、加速度はドライバの空間の値のまま残るので、互いの関係が崩れない。
      const Transform turned = kxsk::apply(correction, world_from_driver);
      FromQuat(turned.rotation, &out->qWorldFromDriverRotation);
      FromVec(turned.translation, out->vecWorldFromDriverTranslation);
      adjusted = Finite(turned.rotation) && kxsk::finite(turned.translation);
    }
  }
  ReleaseSRWLockExclusive(&g_lock);
  return adjusted;
}

void Forward(PoseUpdated original, vr::IVRServerDriverHost* host, uint32_t which, const vr::DriverPose_t& pose,
             uint32_t size) {
  // 大きさの違う構造体には触れない。SteamVR の版が違い、並びが変わっている。
  if (size == sizeof(vr::DriverPose_t)) {
    vr::DriverPose_t adjusted;
    if (Adjust(which, pose, &adjusted)) {
      original(host, which, adjusted, size);
      return;
    }
  }
  original(host, which, pose, size);
}

void Detour006(vr::IVRServerDriverHost* host, uint32_t which, const vr::DriverPose_t& pose, uint32_t size) {
  Forward(g_hook006.original, host, which, pose, size);
}

void Detour005(vr::IVRServerDriverHost* host, uint32_t which, const vr::DriverPose_t& pose, uint32_t size) {
  Forward(g_hook005.original, host, which, pose, size);
}

bool IsDetour(void* function) {
  return function == reinterpret_cast<void*>(&Detour006) || function == reinterpret_cast<void*>(&Detour005);
}

bool WriteSlot(void** slot, void* value) {
  DWORD previous = 0;
  if (!VirtualProtect(slot, sizeof(void*), PAGE_READWRITE, &previous)) return false;
  InterlockedExchangePointer(slot, value);
  DWORD ignored = 0;
  VirtualProtect(slot, sizeof(void*), previous, &ignored);
  return true;
}

// version の IVRServerDriverHost の vtable で、TrackedDevicePoseUpdated を detour へ差し替える。
//
// 関数の本体は書き換えない。vtable の 1 か所を入れ替えるだけなので、
// 同じ関数の本体を書き換える Space Calibrator と並んで動かせる見込みである。
// 呼び出しは「このドライバ、Space Calibrator、SteamVR」の順に通る。
bool Install(vr::IVRDriverContext* context, const char* version, PoseUpdated detour, VtableHook* hook) {
  vr::EVRInitError error = vr::VRInitError_None;
  void* host = context->GetGenericInterface(version, &error);
  if (host == nullptr) return false;

  void** vtable = *reinterpret_cast<void***>(host);
  void** slot = &vtable[kPoseUpdatedSlot];
  // 2 つの版が同じ vtable を使っていれば、先の差し替えがもう入っている。
  if (IsDetour(*slot)) return false;

  hook->original = reinterpret_cast<PoseUpdated>(*slot);
  if (!WriteSlot(slot, reinterpret_cast<void*>(detour))) {
    hook->original = nullptr;
    return false;
  }
  hook->slot = slot;
  return true;
}

void Uninstall(PoseUpdated detour, VtableHook* hook) {
  if (hook->slot == nullptr) return;
  // 入れた後で別のドライバが同じ場所を差し替えていたら、戻さない。
  // 戻すと、そのドライバの差し替えを消してしまう。
  // DLL はプロセスに留めてあるので、残った差し替えが呼ばれても、姿勢をそのまま渡すだけである。
  if (*hook->slot == reinterpret_cast<void*>(detour)) WriteSlot(hook->slot, reinterpret_cast<void*>(hook->original));
  hook->slot = nullptr;
}

DWORD WINAPI PipeThread(LPVOID) {
  // 接続は 1 つずつ受ける。相手は常駐アプリ 1 つで、要求のたびにつなぎ直してくる。
  // 遠隔からの接続は拒む。
  HANDLE pipe = CreateNamedPipeW(
      kxsk::kPipeName, PIPE_ACCESS_DUPLEX,
      PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS, 1,
      sizeof(kxsk::Response), sizeof(kxsk::Request), 0, nullptr);
  if (pipe == INVALID_HANDLE_VALUE) {
    char message[128];
    std::snprintf(message, sizeof(message), "KxSleepKeeper: failed to create the pipe (%lu)\n", GetLastError());
    Log(message);
    return 1;
  }

  while (!g_stop.load()) {
    const bool connected = ConnectNamedPipe(pipe, nullptr) != 0 || GetLastError() == ERROR_PIPE_CONNECTED;
    if (connected && !g_stop.load()) {
      unsigned char buffer[sizeof(kxsk::Request) + 16];
      DWORD read = 0;
      if (ReadFile(pipe, buffer, sizeof(buffer), &read, nullptr)) {
        kxsk::Response response;
        AcquireSRWLockExclusive(&g_lock);
        kxsk::handle_request(g_core, buffer, read, g_hooks.load(), Now(), &response);
        ReleaseSRWLockExclusive(&g_lock);

        DWORD written = 0;
        WriteFile(pipe, &response, sizeof(response), &written, nullptr);
        FlushFileBuffers(pipe);
      }
    }
    DisconnectNamedPipe(pipe);
    if (!connected) Sleep(100);
  }
  CloseHandle(pipe);
  return 0;
}

void StopPipeThread() {
  if (g_pipe_thread == nullptr) return;
  g_stop.store(true);
  // 接続を待っているスレッドを起こすために、自分でつないで閉じる。
  HANDLE client = CreateFileW(kxsk::kPipeName, GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, 0, nullptr);
  if (client != INVALID_HANDLE_VALUE) CloseHandle(client);
  // 読み取りで止まっている場合に備える。
  CancelSynchronousIo(g_pipe_thread);
  WaitForSingleObject(g_pipe_thread, 2000);
  CloseHandle(g_pipe_thread);
  g_pipe_thread = nullptr;
}

// この DLL をプロセスの終わりまで留める。
//
// 差し替えた関数を実行している最中のスレッドがあるときに DLL が外されると、
// そのスレッドは消えたコードへ戻ることになる。留めておけば、外された後に呼ばれても
// 姿勢をそのまま渡すだけで済む。
void PinModule() {
  HMODULE module = nullptr;
  GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
                     reinterpret_cast<LPCWSTR>(&PinModule), &module);
}

class Provider : public vr::IServerTrackedDeviceProvider {
 public:
  vr::EVRInitError Init(vr::IVRDriverContext* context) override {
    VR_INIT_SERVER_DRIVER_CONTEXT(context);
    PinModule();

    std::uint32_t hooks = 0;
    if (Install(context, "IVRServerDriverHost_006", &Detour006, &g_hook006)) hooks |= kxsk::kHookHost006;
    if (Install(context, "IVRServerDriverHost_005", &Detour005, &g_hook005)) hooks |= kxsk::kHookHost005;
    g_hooks.store(hooks);

    char message[128];
    std::snprintf(message, sizeof(message), "KxSleepKeeper: pose hooks installed (mask %u), protocol %u\n", hooks,
                  kxsk::kProtocolVersion);
    Log(message);

    g_stop.store(false);
    g_pipe_thread = CreateThread(nullptr, 0, &PipeThread, nullptr, 0, nullptr);
    if (g_pipe_thread == nullptr) Log("KxSleepKeeper: failed to start the pipe thread\n");
    return vr::VRInitError_None;
  }

  void Cleanup() override {
    StopPipeThread();
    Uninstall(&Detour006, &g_hook006);
    Uninstall(&Detour005, &g_hook005);
    g_hooks.store(0);
    VR_CLEANUP_SERVER_DRIVER_CONTEXT();
  }

  const char* const* GetInterfaceVersions() override { return vr::k_InterfaceVersions; }
  void RunFrame() override {}
  bool ShouldBlockStandbyMode() override { return false; }
  void EnterStandby() override {}
  void LeaveStandby() override {}
};

Provider g_provider;

}  // namespace

extern "C" __declspec(dllexport) void* HmdDriverFactory(const char* interface_name, int* return_code) {
  if (std::strcmp(vr::IServerTrackedDeviceProvider_Version, interface_name) == 0) return &g_provider;
  if (return_code != nullptr) *return_code = vr::VRInitError_Init_InterfaceNotFound;
  return nullptr;
}
