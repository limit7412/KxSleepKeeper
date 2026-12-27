cmake_minimum_required(VERSION 3.20)
project(KxSleepKeeperDriver CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

# 計算と通信の形式の単体テスト。OpenVR にも Windows にも依らないので、Linux でも動く。
add_executable(anchor_core_test test/anchor_core_test.cpp)
target_include_directories(anchor_core_test PRIVATE include)
if(MSVC)
  target_compile_options(anchor_core_test PRIVATE /W4 /utf-8)
else()
  target_compile_options(anchor_core_test PRIVATE -Wall -Wextra)
endif()

enable_testing()
add_test(NAME anchor_core_test COMMAND anchor_core_test)

# ドライバ本体。vrserver.exe に読み込まれる DLL で、Windows でだけ作る。
if(WIN32)
  # CRT は静的にリンクする。
  # DLL は vrserver.exe のプロセスへ読み込まれる。動的な CRT にすると、
  # 利用者の PC に Visual C++ の再頒布可能パッケージが入っていないときに読み込めない。
  set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded")

  add_library(driver_kxsleepkeeper SHARED src/driver_main.cpp)
  target_include_directories(driver_kxsleepkeeper PRIVATE include)
  # 取り込んだヘッダの警告は出さない。直す対象ではない。
  target_include_directories(driver_kxsleepkeeper SYSTEM PRIVATE third_party/openvr)
  # SteamVR は driver_<名前>.dll を探す。lib の接頭辞が付くと見つからない。
  set_target_properties(driver_kxsleepkeeper PROPERTIES PREFIX "" OUTPUT_NAME "driver_kxsleepkeeper")
  if(MSVC)
    target_compile_options(driver_kxsleepkeeper PRIVATE /W4 /utf-8 /EHsc)
  else()
    target_compile_options(driver_kxsleepkeeper PRIVATE -Wall -Wextra)
    target_link_options(driver_kxsleepkeeper PRIVATE -static)
  endif()

  # DLL を vrserver の代わりの実行ファイルへ読み込み、差し替えとパイプを通しで確かめる。
  add_executable(driver_harness test/driver_harness.cpp)
  target_include_directories(driver_harness PRIVATE include)
  target_include_directories(driver_harness SYSTEM PRIVATE third_party/openvr)
  if(MSVC)
    target_compile_options(driver_harness PRIVATE /W4 /utf-8 /EHsc)
  else()
    target_compile_options(driver_harness PRIVATE -Wall -Wextra)
    target_link_options(driver_harness PRIVATE -static)
  endif()
  add_test(NAME driver_harness COMMAND driver_harness $<TARGET_FILE:driver_kxsleepkeeper>)
endif()
