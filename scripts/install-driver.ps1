# 足の向きの固定に使うドライバを SteamVR へ登録する。解除もこのスクリプトで行う。
#
# 登録は、SteamVR に付属する vrpathreg.exe で行う。ドライバのフォルダの場所を SteamVR の
# 設定（openvrpaths.vrpath）へ書くだけで、ファイルは SteamVR のフォルダへ複製しない。
# このため、登録した後でこのフォルダを移動したり消したりすると、SteamVR はドライバを見つけられなくなる。
#
# 登録と解除は、SteamVR を終了してから行う。反映されるのは次に SteamVR を起動したときである。
#
# 使い方（配布物の zip を展開したフォルダで実行する）:
#   powershell -ExecutionPolicy Bypass -File install-driver.ps1             登録する
#   powershell -ExecutionPolicy Bypass -File install-driver.ps1 -Uninstall  解除する
#
# 手元でビルドしたものを登録する場合は、-DriverPath でフォルダを指定する:
#   pwsh scripts/install-driver.ps1 -DriverPath driver-dist\kxsleepkeeper
[CmdletBinding()]
param(
  [switch]$Uninstall,
  # ドライバのフォルダ（driver.vrdrivermanifest があるフォルダ）。
  [string]$DriverPath = ""
)

$ErrorActionPreference = "Stop"

if ($DriverPath -eq "") {
  $DriverPath = Join-Path $PSScriptRoot "driver\kxsleepkeeper"
}
if (-not (Test-Path -LiteralPath (Join-Path $DriverPath "driver.vrdrivermanifest") -PathType Leaf)) {
  throw "ドライバのフォルダが見つからない: $DriverPath"
}
$DriverPath = (Resolve-Path -LiteralPath $DriverPath).Path

# SteamVR の場所は、OpenVR 標準のパス設定ファイルから読む。
$vrpath = Join-Path $env:LOCALAPPDATA "openvr\openvrpaths.vrpath"
if (-not (Test-Path -LiteralPath $vrpath -PathType Leaf)) {
  throw "SteamVR の設定ファイルが見つからない: $vrpath（SteamVR を一度起動してから実行する）"
}
$runtimes = @((Get-Content -LiteralPath $vrpath -Raw | ConvertFrom-Json).runtime)
$vrpathreg = $null
foreach ($runtime in $runtimes) {
  $candidate = Join-Path $runtime "bin\win64\vrpathreg.exe"
  if (Test-Path -LiteralPath $candidate -PathType Leaf) {
    $vrpathreg = $candidate
    break
  }
}
if ($null -eq $vrpathreg) {
  throw "vrpathreg.exe が見つからない。SteamVR がインストールされているかを確かめる"
}

if (Get-Process -Name vrserver -ErrorAction SilentlyContinue) {
  Write-Warning "SteamVR が動いている。登録と解除は、次に SteamVR を起動したときに反映される"
}

if ($Uninstall) {
  Write-Host "==> ドライバの登録を解除する: $DriverPath"
  & $vrpathreg removedriver $DriverPath
} else {
  Write-Host "==> ドライバを登録する: $DriverPath"
  & $vrpathreg adddriver $DriverPath
}
if ($LASTEXITCODE -ne 0) {
  throw "vrpathreg が終了コード $LASTEXITCODE で失敗した"
}

Write-Host "==> いまの登録"
& $vrpathreg show
