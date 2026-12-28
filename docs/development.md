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

## ドライバのビルド（Windows）

足の向きの固定に使う SteamVR ドライバは C++ で書いてあり、本体とは別にビルドする。
必要なものは Visual Studio 2022 以降の C++ ビルドツールと、それに付属する CMake である。

```powershell
pwsh scripts/build-driver.ps1
```

スクリプトは `driver/` を CMake でビルドし、テストを実行し、SteamVR が読める並びで `driver-dist/kxsleepkeeper/` へ置く。
C のランタイムは静的にリンクする。ドライバは vrserver のプロセスへ読み込まれるので、Visual C++ の再頒布可能パッケージの有無で読み込みの成否が変わるのを避けるためである。

テストは 2 つある。
`anchor_core_test` は補正の計算と通信の形式を確かめる。OpenVR にも Windows にも依らないので、Linux でも動く。
`driver_harness` は、ビルドした DLL を vrserver の代わりに読み込み、偽の `IVRServerDriverHost` を渡して、姿勢の横取り、パイプでの指示、終了時の復元を確かめる。こちらは Windows でしか動かない。

手元でビルドしたドライバを SteamVR へ登録するには、SteamVR を終了してから次を実行する。

```powershell
pwsh scripts/install-driver.ps1 -DriverPath driver-dist\kxsleepkeeper
```

解除は `-Uninstall` を付ける。
登録は SteamVR の設定へフォルダの場所を書くだけなので、ビルドし直せば次の SteamVR の起動から新しい DLL が使われる。
SteamVR が動いている間は DLL が開かれており、ビルドの上書きが失敗する。

ドライバのログは SteamVR のログ（`vrserver.txt`）に `KxSleepKeeper:` で始まる行として出る。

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
中身は `KxSleepKeeper/` フォルダの下に置いた exe、`LICENSE.txt`、`THIRD-PARTY-NOTICES.md`、ドライバ一式（`driver/`）、ドライバを登録する `install-driver.ps1` である。
ドライバは exe 単体では配れないので、足の向きの固定を使う利用者は zip を取得する。
自動更新が置き換えるのは exe だけである。ドライバとの通信の形式を変えた版では、利用者が zip からドライバを入れ替える必要がある。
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
cmake -S driver -B driver/build && cmake --build driver/build && ctest --test-dir driver/build
```

最後のクロスコンパイルは、リンクを行わずに Windows 向けの意味解析だけを走らせる。
FFI の宣言やトレイなど、Linux では実行できないコードもここで型検査される。
実行ファイルはできないので、動作の確認には Windows が要る。

最後の行はドライバの単体テストである。Linux ではドライバの DLL 自体はビルドされず、計算と通信の形式のテストだけが走る。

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
- トラッキングを失わせて戻しただけでは、ログへ「高さは変わっていない」の行が出て、基準位置が書き直されないこと
- `height.mode` を `restore` にして、トラッキングを失っている間に基準位置の高さが変わったとき、ログへ「基準位置を書き直す」の行が出て、高さが戻ること。純正の Lighthouse ドライバでは、ロストで SteamVR が設定ファイルを読み直す場合がこれにあたる
- トラッキングできている間に、ほかのアプリでプレイスペースの高さを変えても、書き直されないこと
- 基準位置を 100 ミリ秒ごとに読んでいる間、ほかのアプリでのプレイスペースの移動が妨げられないこと
- 書き直した後、プレイエリアの境界と Room Setup の結果が変わっていないこと
- ログへ出る IVRChaperoneSetup の版（007 か 006 か）
- `sleep.oyasumivr.enabled` を真にしたとき、ログへ「OyasumiVR を見つけた」が出て、睡眠モードの切り替えに合わせて「OyasumiVR 連携」の行が出ること
- XSOverlay を動かした状態で「今の高さを記憶」を選ぶと、HMD の中に通知が出ること
- SteamVR のダッシュボードに「KxSleepKeeper」のタブとアイコンが出て、文字が枠に収まっていること
- タブの「今の高さを記憶」と「高さを今すぐ復元」をレーザーで押せて、結末がボタンの下に出ること
- トラッキングを失わせた後、タブの札と直近の記録が 1 秒ほどで変わること
- SteamVR を終了して起動し直した後も、タブが出ること

足の向きの固定も新しく書いたもので、実機ではまだ一度も動かしていない。
CI が確かめているのは、計算、通信の形式、偽の vrserver に対する横取りとパイプまでである。
ドライバは vrserver に読み込まれるので、初めて試すときは SteamVR が落ちても困らない状況で行う。
SteamVR が起動しなくなった場合は、`install-driver.ps1 -Uninstall` で登録を外す。

- ドライバを登録して SteamVR を起動したとき、SteamVR が通常どおり起動し、`vrserver.txt` に `KxSleepKeeper: pose hooks installed (mask 3)` の行が出ること
- 本体のログへ「ドライバとつながった」が出ること
- Standable のトラッカーが対象として選ばれること。選ばれない場合は、ログの機器の一覧にあるシリアル番号を確かめる
- 固定の 1 秒後に、ログへ「対象の機器の姿勢が、すべてドライバを通っている」が出ること。「通っていない機器がある」が出た場合、仮想関数テーブルの差し替えでは Standable の姿勢を横取りできていない
- 横になって固定し、体の向きを変えたときに、足の向きが固定した時点の向きへ戻ること。回る向きが逆でないこと
- 立ち上がったときに補正が抜け、足が体の下へ戻ること
- `anchor.mode` を `freeze` にしたとき、腰と足がその場で止まること
- 解除したとき、足が跳ねずに 0.5 秒ほどで元へ戻ること
- 本体を終了したとき、10 秒ほどで固定が外れること
- Space Calibrator を併用しているとき、どちらの補正も働くこと
- Standable のベッドモードと併用したときの見え方
- 両手の A ボタンの長押しが、ダッシュボードを閉じた状態と VRChat を前面にした状態の両方で届くこと。使っているコントローラーで A に当たるボタンがどれか
- 振動が、固定で 1 回、解除で 2 回返ること
- 足元の矢印が、腰から足への向きに沿って体のすぐ下に出て、5 秒で消えること
- ダッシュボードのタブの「足アンカー」の札とボタンが枠に収まり、押せること
- SteamVR を終了するとき、vrserver が止まらずに終わること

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
