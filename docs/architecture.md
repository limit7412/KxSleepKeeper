# 設計

このドキュメントは、コードを触る人が最初に読むものである。
何がどこにあるか、どの向きに依存してよいかを述べる。

いまあるのは常駐アプリの骨組みだけで、足の向きの固定や高さの復元はまだ入っていない。
機能を足すときは、ここに書いた分け方に沿ってコンテキストを足す。

## ディレクトリ構成

```
src/
  main.cr                 composition root（依存注入、主ループ、トレイの操作の振り分け）
  config/                 設定
    models.cr               設定ファイルに対応する型
    repository.cr           設定ファイルの読み書きの境界と、実ファイルに対する実装
    usecase.cr              検証、読み込み、再読み込み、保存、アプリ自身の記録の書き戻し
  steamvr/                SteamVR 連携
    ffi.cr                  openvr_api.dll の関数テーブルと定数の宣言
    repository.cr           OpenVR 呼び出しの境界、vrmanifest の読み書きの境界
    openvr_repository.cr    openvr_api.dll を実行時にロードして呼ぶ実装
    usecase.cr              自動起動の登録、解除、同期、終了イベントの受け取り
  error/
    usecase.cr              例外をログとトレイのバルーンへ変える
  runtime/                実行環境
    paths.cr                設定、ログ、vrmanifest の置き場所
    logging.cr              日次ローテーションのログ
    i18n.cr                 UI 文字列の辞書（locales/ をコンパイル時に埋め込む）
    scheduler.cr            終了イベントの確認と再試行の間隔
    tray.cr                 トレイのアイコンとメニュー
    win32.cr                トレイに使う Win32 API の宣言
locales/                  UI 文字列（ja を正とする）
res/                      アイコンとバージョン情報のリソース
spec/                     単体テスト。src/ と同じ並びで置く
scripts/                  ビルドと配布物の作成
tools/                    アイコンの生成
```

## 依存の向き

機能のまとまりをコンテキストと呼び、`src/` の直下のディレクトリ 1 つを 1 つのコンテキストにする。
コンテキストの中は、型（models）、外部との境界（repository）、手順（usecase）に分ける。

- usecase は、境界の抽象クラスだけに依存する。Win32 や OpenVR を直に呼ばない。
- 境界の実装（`openvr_repository.cr`、`FileRepository` など）を選んで usecase へ渡すのは `src/main.cr` だけである。
- `lib` 宣言（FFI）を参照するのは、同じコンテキストの境界の実装だけにする。
- `runtime/` は実行環境の都合（トレイ、ファイルの置き場所、時刻）を引き受ける。ほかのコンテキストから `runtime/` を参照しない。辞書やバルーンが要る場合は、`error/usecase.cr` のように `src/main.cr` から Proc を差し込む。

この分け方にしているのは、usecase を Linux の単体テストで動かすためである。
SteamVR も Windows も要らないテスト用の実装（`spec/support/fakes.cr`）を境界へ差し込めば、登録の同期や設定の書き戻しのような判断の多い手順を、実機なしで確かめられる。

## SteamVR との接続

OpenVR の初期化はプロセスに 1 つしか持てない。
`SteamVR::OpenVRRepository` がその 1 つを持ち、ほかのコンテキストが別のインターフェース（IVROverlay、IVRChaperoneSetup など）を使うときは、`interface` で関数テーブルを受け取る。
関数テーブルはその初期化の間だけ有効なので、受け取った側は `session` の番号を覚えておき、変わっていたら取り直す。

初期化には `VRApplication_Background` を渡す。
SteamVR が動いていないときに SteamVR を起動せず、初期化のほうを失敗させる種別はこれだけである。
SteamVR が動いていないことは `VRInitError_Init_NoServerForBackgroundApp` という初期化の失敗として表れるので、この番号だけは異常として扱わず、60 秒ごとの再試行を続ける。

`openvr_api.dll` は同梱せず、SteamVR がインストールしたものを実行時に探してロードする。
初期化に失敗したときは DLL を手放す。
読み込んだままにすると、常駐している間 SteamVR の更新や再インストールを妨げるためである。

自動起動は、vrmanifest を `%APPDATA%\KxSleepKeeper\` へ書き出して SteamVR へ登録することで行う。
vrmanifest には起動時に解決した実行ファイルの絶対パスを埋めるので、実行ファイルを移動したら次の起動で作り直して登録し直す。

## 設定ファイル

設定は `%APPDATA%\KxSleepKeeper\config.json` に置く。
利用者が編集する項目と、アプリ自身が書き戻す記録（SteamVR への登録の決着）が同じファイルに入る。

この 2 つは書き方を分けてある。
利用者の操作による保存（`Config::Usecase#save`）は、検証を通った全体でファイルを置き換える。
アプリ自身の記録の書き戻し（`#record`）は、そのつどファイルを読み直し、記録だけを載せ替えて書く。
メモリ上の設定で全体を置き換えると、常駐している間に利用者が手で編集した内容を、警告なしに失うためである。

設定を読めなかったときは既定値で起動し、ファイルはそのまま残す。
既定値で書き戻すと、利用者が直す前に内容を失う。

## 主ループ

`src/main.cr` の主ループは、トレイのメッセージ処理と周期の処理を 1 本のスレッドで 10 ミリ秒ごとに回す。
周期の処理は、SteamVR の終了イベントの確認（1 秒ごと）、OpenVR の初期化の再試行（60 秒ごと）、書けなかった記録の書き直し（60 秒ごと）である。
間隔は `runtime/scheduler.cr` が持つ。

トレイのメニューを開いている間は、Win32 の `TrackPopupMenu` が戻らず主ループが止まる。
その間も周期の処理を進めるため、メニューを出している間だけタイマーを仕掛け、そこから同じ 1 拍を回している。
