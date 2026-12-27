# THIRD-PARTY NOTICES

KxSleepKeeper は次のソフトウェアを静的リンクまたはコード同梱の形で利用している。
各ライセンスの全文は、それぞれのリポジトリに収録されているものを参照する。

## Crystal

- ライセンス: Apache License 2.0
- https://github.com/crystal-lang/crystal

Crystal のランタイムと標準ライブラリを含む。
Crystal 自体が同梱する Boehm GC（MIT 系のライセンス）と PCRE2（BSD ライセンス）を併せて含む。

## OpenSSL

- ライセンス: Apache License 2.0
- https://github.com/openssl/openssl

更新の確認と取得で行う HTTPS 通信に使う。Crystal の Windows 配布物が同梱するものを静的リンクしている。

## zlib

- ライセンス: zlib License
- https://github.com/madler/zlib

HTTP の応答の展開に使う。Crystal の Windows 配布物が同梱するものを静的リンクしている。

## ovr_overlaykit_cr

- ライセンス: MIT License
- https://github.com/limit7412/ovr_overlaykit_cr

SteamVR のダッシュボードへ出す画面の下の層（描画、IVROverlay への接続、レーザーの入力）に用いる。
ソースを取り込んでビルドする。
このライブラリは Fluent UI System Icons と Fluent UI の設計の値（どちらも MIT License、Microsoft）を写したコードを含む。
詳細はライブラリの THIRD-PARTY-NOTICES.md を参照する。

## OpenVR SDK

- ライセンス: BSD 3-Clause License
- https://github.com/ValveSoftware/openvr

openvr_api.dll 自体は同梱しない。
SteamVR がインストールしたものを実行時にロードして呼び出す。
KxSleepKeeper は OpenVR のヘッダに記述された関数テーブルの構造と定数を写したコードを含むため、
その部分について BSD 3-Clause License の表記を掲げる。

足の向きの固定に使うドライバ（`driver_kxsleepkeeper.dll`）は、OpenVR SDK のヘッダ `openvr_driver.h` を取り込んでビルドしている。
ヘッダとライセンスの全文は `driver/third_party/openvr/` に置き、配布物の zip には全文を `driver/OPENVR-LICENSE.txt` として含める。

## OpenVR Space Calibrator

- ライセンス: MIT License
- https://github.com/pushrax/OpenVR-SpaceCalibrator

ドライバが別のドライバの機器の姿勢を書き換える方式（`IVRServerDriverHost::TrackedDevicePoseUpdated` を横取りし、`qWorldFromDriverRotation` と `vecWorldFromDriverTranslation` へ補正を掛ける）を参考にした。
コードは写していない。横取りの方法も異なり、関数の書き換えではなく仮想関数テーブルの差し替えで行っている。

## KxNotifyUtils

- ライセンス: MIT License
- https://github.com/limit7412/KxNotifyUtils

常駐アプリの骨組み（トレイ、設定、ログ、SteamVR 連携、更新、OyasumiVR 連携、XSOverlay への通知、ビルドとリリースの手順）を移植している。

## KxSleepKeeper

- ライセンス: MIT License
- https://github.com/limit7412/KxSleepKeeper
