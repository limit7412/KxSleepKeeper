# 開発ガイド

## ビルド（Windows）

必要なものは次のとおりである。

- Visual Studio 2022 以降の C++ ビルドツール（`rc.exe` と `link.exe` に PATH が通っていること）
- Crystal の Windows 版（MSVC ツールチェーン）

```powershell
pwsh scripts/build.ps1
```

このスクリプトは順に、shard を取得し、リソースをコンパイルし、本体をリンクする。
出来上がるのは `KxSleepKeeper.exe` の 1 ファイルである。

CI とリリースも同じスクリプトを呼ぶ。
複合アクション（`.github/actions/build-windows`）が持つのは、MSVC と Crystal を用意すること、これを呼ぶこと、出来た exe を検査することだけである。
手順を 2 か所に書くと、片方だけ直したときに配布物と手元ビルドが食い違い、しかも手元では再現しないため気付けない。

バージョンを埋める場合は `-Version` を渡す。
省略すると `src/main.cr` と `res/kxsleepkeeper.rc` の既定値のままになる。
渡した場合は `res/kxsleepkeeper.rc` を書き換えてリソースをコンパイルし、その後で元へ戻す。
作業ツリーは汚れない。

```powershell
pwsh scripts/build.ps1 -Version 1.2.3
```

以下はスクリプトが渡している指定のうち、外すとビルドは通るのに配布先で壊れるものである。

`--static` は exe を 1 ファイルで動かすために要る。

Crystal の Windows 配布物は、依存ライブラリを静的版（`lib/z.lib` など）とインポートライブラリ（`lib/z-dynamic.lib` など）の両方で持っている。
コンパイラは `--static` なら `-static`、既定では `-dynamic` を付けた名前を先に探す。
`-static` 版は配布物に無いため `--static` では素の名前、つまり静的版が選ばれる。

付けずにビルドすると `gc.dll` や `iconv-2.dll` を要求する exe ができる。
手元では Crystal がそれらの DLL を exe の隣へ複製するので動いてしまい、exe だけを配ったときに初めて起動しなくなる。

`/SUBSYSTEM:WINDOWS` はコンソールを開かせないために要る。
付けないとコンソールの exe になり、起動のたびにコンソールウィンドウが残る。
トレイ常駐であり、標準出力へは何も書かないため失うものは無い。

普通ならここでエントリポイントも変えることになる。
`/SUBSYSTEM:WINDOWS` はリンカの既定エントリを `wWinMainCRTStartup` にし、`WinMain` が無いとリンクが止まるためである。
Crystal が `/ENTRY:wmainCRTStartup` を明示しているので、そちらは起きない。

コンソールが無いと標準出力と標準エラーは閉じたハンドルになる。
`src/main.cr` の末尾が起動を囲んでいるのはそのためで、漏れた例外はログファイルへ書いてから終える。

`openvr_api.dll` はリンクしない。
SteamVR がインストールしたものを実行時に探してロードする。

## バージョンとリリース

版の source of truth はタグである。
リポジトリに書かれているバージョンは手元でビルドしたときの既定値であり、リリースの版を決めるものではない。

- `src/main.cr` の `VERSION` は環境変数 `KXSLEEPKEEPER_VERSION` から読む。渡さなければ `0.1.0-dev` になる。
- `res/kxsleepkeeper.rc` のバージョン情報は、ビルドのスクリプトがワークスペース上で書き換える。コミットはしない。

タグは `X.Y.Z` を安定版、`X.Y.Z-testN` をプレリリースとする。

### プレリリース（自動）

`master` へ取り込むと `.github/workflows/prerelease.yml` が動く。
最新の安定版タグからパッチを 1 つ上げた `X.Y.(Z+1)` を次期バージョンとし、`-testN` の N を進めてタグを打ち、exe と zip を添えたプレリリースを作る。
安定版をまだ出していない間は `0.0.0` を起点にするので、最初のプレリリースは `0.0.1-test1` になる。

exe の中身が変わらない変更（spec、ドキュメント、ワークフロー自身）では作らない。
判定しているパスの一覧はワークフロー内にある。

マイナーやメジャーを上げたいプレリリースは手動で作る。

### 安定版リリース（手動）

GitHub でタグ `X.Y.Z` のリリースを作って公開すると、`.github/workflows/release.yml` が exe をビルドして添付する。
同じ公開を契機に `.github/workflows/cleanup-prerelease.yml` が動き、その安定版以下のプレリリースとタグを削除する。

プレリリースを正式リリースへ昇格した場合は、昇格前の公開時点で exe が添付済みのため何も動かない。

### 配布用の zip

リリースとプレリリースには、exe と並べて `KxSleepKeeper-<バージョン>.zip` も添付する。
中身は `KxSleepKeeper/` フォルダの下に置いた exe、`LICENSE.txt`、`THIRD-PARTY-NOTICES.md` である。
作るのは `scripts/package.ps1` で、手元でも `pwsh scripts/package.ps1 -Version 1.2.3` で同じものを作れる。

### ワークフローが使うアクションの固定

ワークフローの `uses:` が指すアクションのコミットは、`.github/workflows/actions.lock` に記録してある。
`uses:` を足したり版を変えたりしたら、`gh actions-lock` を実行してこのファイルを更新する。
食い違いは `.github/workflows/verify-lockfile.yml` が検出する。

## テスト

```
crystal spec
```

外部境界をテスト用実装に差し替えているため、SteamVR も設定ファイルも要らない。
差し替えの実装は `spec/support/fakes.cr` にある。

## Linux で確認できること

開発の主な確認は Linux 上でも行える。

```
shards install
crystal tool format --check src spec
crystal spec
crystal build --cross-compile --target x86_64-pc-windows-msvc src/main.cr -o kx
```

最後のクロスコンパイルは、リンクを行わずに Windows 向けの意味解析だけを走らせる。
FFI の宣言やトレイなど、Linux では実行できないコードもここで型検査される。
実行ファイルはできないので、動作の確認には Windows が要る。

CI もこの 2 段構成を採っている。
Linux のジョブで書式と単体テストとクロスコンパイルを回し、Windows のジョブで実際のビルドと単体テストを行う。

## 実機でしか確かめられないこと

次の項目は、SteamVR が動く Windows の環境でないと確認できない。
KxNotifyUtils から移植したコードであり、移植元では動いているが、このリポジトリのビルドではまだ確かめていない。

- トレイにアイコンが出て、メニューから設定ファイルとログフォルダを開けること
- SteamVR の起動で自動起動し、終了で一緒に終了すること
- SteamVR を起動していない状態で手動起動したとき、SteamVR が起動しないこと
- SteamVR より先に手動起動した場合でも、60 秒の再試行で登録と終了の連動が働くこと
- 実行ファイルを移動したときに vrmanifest が作り直され、次回の SteamVR 起動で新しいパスから起動すること
- Explorer を再起動したあと、トレイアイコンが登録し直されること
- 新しいリリースがあるときにバルーンが出て、トレイメニューからダウンロードできること
- ダウンロードした実行ファイルが次回の起動で置き換わり、置き換えた側が常駐へ入ること
- 「更新を適用して再起動」で、アイコンが消えずに新しいバージョンへ切り替わること

高さの保護は移植ではなく新しく書いたもので、実機ではまだ一度も動かしていない。
単体テストが確かめているのは判定の手順だけであり、OpenVR を呼ぶ部分は次の項目で確かめる。

- HMD を覆ってトラッキングを失わせ、戻したときに、ログへ「HMD がトラッキングを失った」と「復帰した」の行が出ること
- 純正の Lighthouse ドライバと openhouse のどちらでも、同じようにロストを検知すること
- `height.mode` が `observe` の間、プレイスペースの高さが変わらないこと
- トレイメニューの「今の高さを記憶」で出る高さが、床から HMD までの高さとして妥当な値であること
- プレイスペースの高さをほかのアプリで変えた後に「高さを今すぐ復元」を選ぶと、覚えた高さへ戻ること。上がる向きと下がる向きの両方で確かめる
- `height.mode` を `restore` にしてトラッキングを失わせたとき、ログへ「基準位置を書き直す」の行が出て、高さが戻ること
- 書き直した後、プレイエリアの境界と Room Setup の結果が変わっていないこと
- ログへ出る IVRChaperoneSetup の版（007 か 006 か）
- `sleep.oyasumivr.enabled` を真にしたとき、ログへ「OyasumiVR を見つけた」が出て、睡眠モードの切り替えに合わせて「OyasumiVR 連携」の行が出ること
- XSOverlay を動かした状態で「今の高さを記憶」を選ぶと、HMD の中に通知が出ること
- SteamVR のダッシュボードに「KxSleepKeeper」のタブとアイコンが出て、文字が枠に収まっていること
- タブの「今の高さを記憶」と「高さを今すぐ復元」をレーザーで押せて、結末がボタンの下に出ること
- トラッキングを失わせた後、タブの札と直近の記録が 1 秒ほどで変わること
- SteamVR を終了して起動し直した後も、タブが出ること

更新の確認は GitHub の API を認証なしで読む。
リポジトリが非公開の間はリリースの一覧を取得できないため、確認は「取得できなかった」で終わる。

## アイコンを作り直す

トレイと実行ファイルのアイコンは生成物をリポジトリに含めている。
作り直す場合は次を実行する。

```
python3 tools/generate_icon.py
```

`res/kxsleepkeeper.ico` と `res/kxsleepkeeper-test.ico` の 2 つができる。
後者は地と印の色を入れ替えたもので、版の名前に `-test` が付くプレリリースに埋める。
どちらを埋めるかは `scripts/build.ps1` が `-Version` の値から決める。
