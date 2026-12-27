# KxSleepKeeper

日本語 | [English](README.en.md)

KxSleepKeeper は、VR の中で眠るときに、足の向きとプレイスペースの高さを保つための Windows 常駐アプリケーションである。

VR 睡眠では、寝返りで腰と足のトラッカーの推定がずれて足が思わぬ方向を向いたり、HMD のトラッキングが途切れて戻ったあとに床の高さが変わったりする。
KxSleepKeeper は SteamVR と一緒に起動し、これらを眠っている間に直すことを目指している。

## 現在の状態

開発を始めたところで、まだ補正の機能は入っていない。
いま入っているのは、機能を載せるための常駐アプリの骨組みである。

- タスクトレイに常駐する
- SteamVR の起動に合わせて自動起動し、SteamVR の終了に合わせて終了する
- 設定ファイルを読み、手で編集したものを再読み込みする
- 日次でローテーションするログを書く

次の機能はこれから実装する。

- 足の向きの固定（SteamVR ドライバとして実装する）
- トラッキングが途切れて戻ったときの高さの復元
- SteamVR のダッシュボードから行う設定と状態の確認

## 動作要件

- Windows 10 以降
- SteamVR

## 使い方

1. `KxSleepKeeper.exe` を好きな場所に置いて実行する。タスクトレイにアイコンが出る。
2. SteamVR が動いていれば、初回の起動で SteamVR の自動起動へ登録する。次からは SteamVR と一緒に起動する。

登録と解除はトレイメニューから切り替えられる。
SteamVR が動いていないときに起動した場合は、SteamVR を起動せずに常駐を続け、SteamVR が起動した時点で登録する。

設定とログと生成した vrmanifest は `%APPDATA%\KxSleepKeeper\` に書く。

## 開発

ビルドとテストの手順は [開発ガイド](docs/development.md)、コードの構成は [設計](docs/architecture.md) にある。

## ライセンス

[MIT License](LICENSE)。
依存するソフトウェアのライセンスは [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) にある。
