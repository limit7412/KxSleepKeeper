# 足の向きの固定

日本語 | [English](foot-anchor.en.md)

Standable のような、頭と手から体を推定する仮想トラッカーは、寝返りのあとで足の向きが頭に対して曲がることがある。
KxSleepKeeper は、固定した時点の向きを覚え、腰と足のトラッカーの姿勢をその向きへ回して戻す。

姿勢の書き換えは SteamVR のプロセスの中でしか行えないので、この機能は SteamVR ドライバを使う。
ドライバを登録していない場合、ほかの機能はそのまま動き、固定の操作だけが「ドライバが応答しません」で終わる。

**この機能は実機の SteamVR でまだ一度も動かしていない。**
ドライバは SteamVR 本体（vrserver）に読み込まれるので、不具合があると SteamVR 全体に影響しうる。
試すときは、眠る前ではなく、起きている間に確かめてほしい。
SteamVR が起動しなくなった場合の戻し方は「ドライバを外す」に書いた。

## ドライバを入れる

1. 配布物の zip（`KxSleepKeeper-<バージョン>.zip`）を、今後も動かさない場所へ展開する。SteamVR へ登録するのは展開したフォルダの場所であり、あとで移動すると読み込まれなくなる。
2. SteamVR を終了する。
3. 展開したフォルダで PowerShell を開き、次を実行する。

   ```powershell
   powershell -ExecutionPolicy Bypass -File install-driver.ps1
   ```

4. SteamVR を起動する。ログ（`%APPDATA%\KxSleepKeeper\logs\`）に「ドライバとつながった」が出れば、登録できている。

## ドライバを外す

SteamVR を終了し、同じフォルダで次を実行する。

```powershell
powershell -ExecutionPolicy Bypass -File install-driver.ps1 -Uninstall
```

スクリプトを使えない場合は、`%LOCALAPPDATA%\openvr\openvrpaths.vrpath` をテキストエディタで開き、`external_drivers` の配列から `kxsleepkeeper` で終わる行を消す。
SteamVR の設定画面（スタートアップ / シャットダウン → アドオンの管理）で `kxsleepkeeper` をオフにしても、読み込まれなくなる。

## 固定と解除

次のどれでも切り替えられる。

- 両手のコントローラーの A ボタンを同時に 2 秒押し続ける
- ダッシュボードのタブの「足アンカー」のボタン
- トレイメニューの「足の向きを固定」

固定できたときは振動が 1 回、解除したときは 2 回、固定できなかったときは短く 4 回返る。
固定できたときは、足元に向きを示す矢印が 5 秒だけ出る。

固定は、体を横にしている間だけ働く。
頭と腰の水平の距離が 20 cm より近いとき、つまり立っているか座っているときは、向きを決められないので補正しない。
距離が 40 cm を超えるまでは、補正を少しずつ強める。

KxSleepKeeper が終了するか応答しなくなったときは、10 秒でドライバが自分から固定を外す。

## 設定

| 項目 | 既定値 | 内容 |
| --- | --- | --- |
| `anchor.enabled` | `true` | 足の向きの固定を使うか |
| `anchor.mode` | `"direction"` | `"direction"` は向きだけを戻し、足の動きは残す。`"freeze"` は腰と足を固定した時点の姿勢で止める |
| `anchor.follow_sleep` | `true` | OyasumiVR の睡眠モードに入ったときに固定し、出たときに解除する。`sleep.oyasumivr.enabled` が真のときだけ働く |
| `anchor.tracking_system` | `"standable"` | 対象にするトラッカーのトラッキングシステム名 |
| `anchor.marker_seconds` | `5.0` | 矢印を出しておく秒数。`0` で出さない |
| `input.long_press.enabled` | `true` | ボタンの長押しで切り替えるか |
| `input.long_press.button` | `"a"` | 長押しするボタン。`"a"`、`"application_menu"`、`"grip"`、`"trigger"`、`"touchpad"`、`"system"` |
| `input.long_press.hands` | `"both"` | `"both"` は両手の同時押し、`"either"` はどちらかの手、`"left"` と `"right"` は決まった片手 |
| `input.long_press.hold_seconds` | `2.0` | 押し続ける秒数 |
| `input.long_press.haptics` | `true` | 結果を振動で返すか |

対象のトラッカーは、シリアル番号の文字列から腰、胸、膝、足を見分ける。
見分けられなかった場合は、ログに機器の一覧が出る。
