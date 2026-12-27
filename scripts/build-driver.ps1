# 足の向きの固定に使う SteamVR ドライバをビルドし、SteamVR へ登録できる形のフォルダへ並べる。
#
# 手元でも CI でもこのスクリプトを使う。本体のビルド（scripts/build.ps1）とは分けてある。
# ドライバは C++ で、本体とは道具も成果物も別である。
#
# 前提:
#   - Visual Studio 2022 以降の C++ ビルドツール（cmake に PATH が通っていること）
#
# 使い方:
#   pwsh scripts/build-driver.ps1             リリースビルドして driver-dist/ へ並べる
#   pwsh scripts/build-driver.ps1 -DebugBuild デバッグビルド
#
# 出来上がるフォルダ:
#   driver-dist/kxsleepkeeper/driver.vrdrivermanifest
#   driver-dist/kxsleepkeeper/bin/win64/driver_kxsleepkeeper.dll
[CmdletBinding()]
param(
  [switch]$DebugBuild,
  [string]$Output = "driver-dist"
)

$ErrorActionPreference = "Stop"

function Assert-LastExitCode([string]$What) {
  if ($LASTEXITCODE -ne 0) {
    throw "$What が終了コード $LASTEXITCODE で失敗した"
  }
}

$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$configuration = if ($DebugBuild) { "Debug" } else { "Release" }

Write-Host "==> ドライバをビルドする ($configuration)"
cmake -S driver -B driver/build -A x64
Assert-LastExitCode "cmake の構成"
cmake --build driver/build --config $configuration
Assert-LastExitCode "ドライバのビルド"

# ビルドした DLL を、vrserver の代わりの実行ファイルへ読み込んで動かす。
# 姿勢の差し替えとパイプは、単体テストでは確かめられない。
Write-Host "==> ドライバを検査する"
ctest --test-dir driver/build -C $configuration --output-on-failure
Assert-LastExitCode "ドライバの検査"

# SteamVR は、ドライバのフォルダの直下に driver.vrdrivermanifest、
# bin/win64 の下に driver_<名前>.dll がある並びを前提にする。
Write-Host "==> $Output へ並べる"
$destination = Join-Path $root (Join-Path $Output "kxsleepkeeper")
if (Test-Path -LiteralPath $destination) { Remove-Item -LiteralPath $destination -Recurse -Force }
$binary = Join-Path $destination "bin\win64"
New-Item -ItemType Directory -Force -Path $binary | Out-Null

Copy-Item "driver\resources\driver.vrdrivermanifest" (Join-Path $destination "driver.vrdrivermanifest")
Copy-Item "driver\build\$configuration\driver_kxsleepkeeper.dll" (Join-Path $binary "driver_kxsleepkeeper.dll")

Write-Host "==> 完成: $destination"
