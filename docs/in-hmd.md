# HMD の中での表示と通知

日本語 | [English](in-hmd.en.md)

KxSleepKeeper の状態と操作の結末は、HMD を被ったまま 2 つの方法で確かめられる。
SteamVR のダッシュボードのタブは開いたときに状態を見せ、XSOverlay への通知は出来事が起きた時点で知らせる。

## ダッシュボードのタブ

SteamVR のダッシュボードに「KxSleepKeeper」のタブが出る。
HMD を被ったまま、次の内容を確かめられる。

- HMD のトラッキングの状態と、トラッキングを失った回数
- 高さの保護の動かし方と、記憶した高さ
- OyasumiVR の睡眠モード
- 直近の記録（トラッキングを失っていた秒数、高さの差、その扱い）

タブには「今の高さを記憶」と「高さを今すぐ復元」のボタンがあり、トレイメニューと同じ操作になる。
設定の変更はタブからは行えない。設定ファイルを編集する。

タブが要らない場合は、設定ファイルの `dashboard.enabled` を `false` にする。

## XSOverlay への通知

[XSOverlay](https://store.steampowered.com/app/1173510/XSOverlay/) が同じ PC で動いていれば、次の内容を HMD の中へ通知する。

- 手動の操作（高さの記憶と復元）の結末
- 自動で高さを戻したこと、戻すべきずれを戻せなかったこと

自動の通知は音を鳴らさない。OyasumiVR との連携を有効にしている場合、睡眠モードの間は自動の通知を出さない。

| 項目 | 既定値 | 内容 |
| --- | --- | --- |
| `xsoverlay.enabled` | `true` | XSOverlay へ通知を出す |
| `xsoverlay.port` | `42070` | XSOverlay の WebSocket API のポート |
