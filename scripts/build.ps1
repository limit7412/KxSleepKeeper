# KxSleepKeeper を 1 ファイルの exe としてビルドする。
#
# 手元でも CI でもこのスクリプトを使う。
# 複合アクション（.github/actions/build-windows）が持つのは、MSVC と Crystal を用意すること、
# このスクリプトを呼ぶこと、出来た exe を検査することだけである。
# 手順を 2 か所に書くと、片方だけ直したときに配布物と手元ビルドが食い違う。
#
# 前提:
#   - Visual Studio 2022 以降の C++ ビルドツール（rc.exe と link.exe に PATH が通っていること）
#   - Crystal の Windows 版（MSVC ツールチェーン）
#
# 使い方:
#   pwsh scripts/build.ps1                リリースビルド
#   pwsh scripts/build.ps1 -DebugBuild    デバッグビルド
#   pwsh scripts/build.ps1 -Version 1.2.3 バージョンを埋めてビルドする
#   pwsh scripts/build.ps1 -RequireDriver ドライバが無ければ失敗させる（配布物のビルド）
#
# 足の向きの固定に使うドライバは、本体の exe へ埋める。先に scripts/build-driver.ps1 で
# driver-dist/ を作っておくと、このスクリプトがリソースとして取り込む。
# driver-dist/ が無ければ、ドライバを持たない本体ができる。その本体は、ドライバの導入だけができない。
#
# PowerShell の共通パラメータに -Debug があるため、独自のスイッチは -DebugBuild とする。
[CmdletBinding()]
param(
  [switch]$DebugBuild,
  [string]$Output = "KxSleepKeeper.exe",
  # 実行ファイルへ埋めるバージョン。
  # 空にすると src/main.cr と res/kxsleepkeeper.rc の既定値のままビルドする。
  [string]$Version = "",
  # scripts/build-driver.ps1 が並べたドライバのフォルダ。
  [string]$Driver = "driver-dist/kxsleepkeeper",
  # ドライバを埋められないときに失敗させる。配布物を作るビルドで付ける。
  [switch]$RequireDriver
)

$ErrorActionPreference = "Stop"

# ネイティブコマンドの非ゼロ終了は $ErrorActionPreference では止まらない設定がある。
# 呼ぶたびに終了コードを自分で確かめる。
function Assert-LastExitCode([string]$What) {
  if ($LASTEXITCODE -ne 0) {
    throw "$What が終了コード $LASTEXITCODE で失敗した"
  }
}
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

Write-Host "==> 依存 shard を取得する"
shards install
Assert-LastExitCode "shards install"

# バージョンを埋めてからリソースをコンパイルする。
#
# 本体側のバージョンは KXSLEEPKEEPER_VERSION から読むが、exe のプロパティに出る
# バージョン情報はリソースが持つため、こちらは書き換えて渡す。
#
# 書き換えるのは追跡対象のファイルであり、済んだら必ず元へ戻す。
# 戻さないと、次に -Version 無しでビルドしたときに Crystal 側は 0.1.0-dev なのに
# exe のバージョン情報だけ前回の値が残り、引数の約束に反する。
# 別の場所に一時ファイルを作る手は使えない。この .rc はアイコンを相対パスで参照している。
#
# タグが版の source of truth であり、リポジトリ側の値は手元ビルドの既定値である。
$resourceScript = "res/kxsleepkeeper.rc"
$resourceBackup = $null

try {
  if ($Version -ne "") {
    Write-Host "==> バージョンをリソースへ埋める"

    # FILEVERSION と PRODUCTVERSION は数値 4 つしか置けない。
    # -testN のようなプレリリース識別子は入らないため、X.Y.Z だけを使う。
    if ($Version -notmatch '^(\d+)\.(\d+)\.(\d+)') {
      throw "バージョン '$Version' から X.Y.Z を読み取れなかった"
    }
    $numeric = "$($Matches[1]), $($Matches[2]), $($Matches[3]), 0"

    # 書き換える前に控えを取る。
    # 戻しはコピーで行う。読み書きを往復させると、改行や符号化の扱いで元と 1 バイト違いうる。
    #
    # 置き場所はビルドごとに一意にする。固定の名前にすると、同じ利用者が別の
    # チェックアウトを同時にビルドしたときに互いの控えを上書きし、先に終わったほうが
    # 消した後で、もう一方の戻しが対象を失う。そちらの .rc は書き換わったまま残る。
    #
    # 戻す対象として登録するのは、控えを取り切れてからにする。
    # GetTempFileName は空のファイルを作るため、先に登録するとコピーが失敗した場合に
    # finally がその空ファイルで .rc を上書きし、追跡対象の中身を消してしまう。
    $backup = [System.IO.Path]::GetTempFileName()
    Copy-Item $resourceScript $backup -Force
    $resourceBackup = $backup

    $rc = Get-Content $resourceScript -Raw
    $rc = $rc -replace '(?m)^FILEVERSION .*$', "FILEVERSION $numeric"
    $rc = $rc -replace '(?m)^PRODUCTVERSION .*$', "PRODUCTVERSION $numeric"
    # 文字列側は識別子を含む完全なバージョンを載せる。末尾の \0 はリソースの記法。
    $rc = $rc -replace '(?m)^([ \t]*VALUE "FileVersion", ").*$', ('${1}' + $Version + '\0"')
    $rc = $rc -replace '(?m)^([ \t]*VALUE "ProductVersion", ").*$', ('${1}' + $Version + '\0"')

    # プレリリース（-testN）では、地と印の色を入れ替えたアイコンを埋める。
    # 安定版と並べて入れているときに、トレイとタスクバーで見分けられる。
    if ($Version -like "*-test*") {
      # 行末は見ない。改行が CRLF のチェックアウトでは、$ が \r の手前に合わない。
      $rc = $rc -replace '(?m)^1 ICON "kxsleepkeeper\.ico"', '1 ICON "kxsleepkeeper-test.ico"'
      # 行の書き方が変わって置き換わらなかったら、安定版と同じアイコンのまま出てしまう。黙って進めない。
      if ($rc -notmatch '(?m)^1 ICON "kxsleepkeeper-test\.ico"') {
        throw "res/kxsleepkeeper.rc のアイコンの行を、プレリリースのアイコンへ書き換えられなかった"
      }
    }

    # BOM を付けずに書き戻す。Set-Content の既定は PowerShell の版で変わる。
    [System.IO.File]::WriteAllText(
      (Join-Path $PWD $resourceScript), $rc, (New-Object System.Text.UTF8Encoding $false))

    Write-Host "リソースへ埋めたバージョン: $Version (数値は $numeric)"
  }

  # ドライバのファイルを RCDATA として足す。
  #
  # ID は src/driver/resource_bundle.cr の ENTRIES と揃える。
  # OpenVR SDK のライセンスも埋める。ドライバはそのヘッダを取り込んでビルドしており、
  # 本体がドライバを書き出すときに、ライセンスの全文を並べて置くためである。
  #
  # 追跡対象の .rc へは書かない。ビルドの成果物を指す行であり、ドライバをビルドしていない手元では
  # 指す先が無い。バージョンと同じく、コンパイルの間だけ足して元へ戻す。
  # キーは文字列にする。順序付きの辞書は、整数で引くと「何番目」として読む。
  $driverFiles = [ordered]@{
    "101" = "$Driver/bin/win64/driver_kxsleepkeeper.dll"
    "102" = "$Driver/driver.vrdrivermanifest"
    "103" = "driver/third_party/openvr/LICENSE"
  }
  $missing = @($driverFiles.Values | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Leaf) })
  if ($missing.Count -eq 0) {
    Write-Host "==> ドライバをリソースへ埋める"

    if ($null -eq $resourceBackup) {
      $backup = [System.IO.Path]::GetTempFileName()
      Copy-Item $resourceScript $backup -Force
      $resourceBackup = $backup
    }

    # .rc の文字列では、\\ と書いて区切りの \ を 1 つ表す。
    $lines = foreach ($id in $driverFiles.Keys) {
      $full = (Resolve-Path -LiteralPath $driverFiles[$id]).Path.Replace('\', '\\')
      "$id RCDATA `"$full`""
    }
    [System.IO.File]::AppendAllText(
      (Join-Path $PWD $resourceScript), "`r`n" + ($lines -join "`r`n") + "`r`n",
      (New-Object System.Text.UTF8Encoding $false))
    $lines | ForEach-Object { Write-Host "  $_" }
  } elseif ($RequireDriver) {
    throw "ドライバを埋められない。先に scripts/build-driver.ps1 を実行する（無いファイル: $($missing -join ', ')）"
  } else {
    Write-Warning "ドライバが無いため、ドライバを持たない本体をビルドする（無いファイル: $($missing -join ', ')）"
  }

  Write-Host "==> リソースをコンパイルする"
  rc.exe /nologo /fo res\kxsleepkeeper.res res\kxsleepkeeper.rc
  Assert-LastExitCode "リソースのコンパイル"
} finally {
  # 途中で落ちても戻す。書き換えたまま抜けると、次のビルドが古い版を載せる。
  if ($null -ne $resourceBackup) {
    Copy-Item $resourceBackup $resourceScript -Force
    Remove-Item $resourceBackup -Force
  }
}

Write-Host "==> 本体をビルドする"
$resource = Join-Path $root "res\kxsleepkeeper.res"

# /SUBSYSTEM:WINDOWS を付けないとコンソールの exe になり、起動のたびに
# コンソールウィンドウが残る。トレイ常駐であり、標準出力へは何も書かない。
#
# 普通ならここでエントリポイントも変える必要がある。
# /SUBSYSTEM:WINDOWS はリンカの既定エントリを wWinMainCRTStartup にするためである。
# Crystal が /ENTRY:wmainCRTStartup を明示しているので、そちらは起きない。
#
# 置き場所に空白が入っていても壊れないよう、パスは引用符で囲む。
$linkFlags = "/SUBSYSTEM:WINDOWS `"$resource`""
Write-Host "link flags: $linkFlags"

# --static は配布物を exe 1 ファイルにするために要る。
# 付けないと Crystal が同梱する DLL のインポートライブラリが選ばれ、
# zlib1.dll などを要求する exe になる。
$arguments = @("build", "src/main.cr", "-o", $Output, "--static", "--link-flags", $linkFlags)
if (-not $DebugBuild) { $arguments += @("--release", "--no-debug") }

# 本体へ埋めるバージョンは、コンパイルの間だけ環境変数で渡し、済んだら元へ戻す。
#
# 環境変数は PowerShell のセッションに残る。入れたままにすると、同じセッションで次に
# -Version 無しでビルドしたときに、リソースは既定値なのに本体だけ前回の版を名乗る。
# -Version が空のときは変数を外してからコンパイルする。呼び出し元のセッションに
# 値が残っていても、引数どおり既定値でビルドするためである。
$previousVersion = $env:KXSLEEPKEEPER_VERSION
try {
  if ($Version -ne "") {
    $env:KXSLEEPKEEPER_VERSION = $Version
  } else {
    Remove-Item Env:KXSLEEPKEEPER_VERSION -ErrorAction SilentlyContinue
  }
  crystal @arguments
  Assert-LastExitCode "本体のビルド"
} finally {
  if ($null -ne $previousVersion) {
    $env:KXSLEEPKEEPER_VERSION = $previousVersion
  } else {
    Remove-Item Env:KXSLEEPKEEPER_VERSION -ErrorAction SilentlyContinue
  }
}

Write-Host "==> 完成: $Output"
