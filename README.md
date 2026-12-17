# Kindle ISC Remote

プラネタリウム投影中、解説者が手元に持ったKindle Paperwhiteから、Interstellar Console（ISC）経由でStellariumを操作するKOReaderプラグインである。横持ち・ダークテーマ既定、大きなボタンで、同一LAN内で認証なしに使う。

ISCについては公式ページを参照: http://www.obs.jp/isc/index.ja.html

現在の版はv0.3.7である。

## できること

画面はタブ式（一般／春／夏／秋／冬／天体／設定）である。

- 一般タブ: 星座線・星座名・境界線のON/OFF、星座絵Off／濃度1〜5、光害・太陽系のON/OFF、光害OFF、太陽系OFF、時間の停止／再開、倍率×1/×10/×60/×300、±10分・±1時間、今夜20時、今へ戻す。大気・霧・風景・方角・恒星名称・天の川光量・座標線・アステリズム名は2ページ目にある
- 春／夏／秋／冬タブ: 左側に星座線・星座名・星座絵・境界線のON/OFF、右側に季節別の個別星座、アステリズム、恒星、全88・黄道12・全解除
- 天体タブ: 太陽系名称・軌道、惑星サイズ段階、星雲・星団の表示・カタログ・ヒント量・名称量
- 設定タブ: 左側にホストの登録・切替・削除、接続テスト、アップデート確認、テーマ、横持ちの向き、ヘルプ。右側に現在のステータス（ホスト、IPアドレス、接続状態、リモートID、スカイカルチャー等）
- 最上部にStellarium内の日時と倍率、現在時刻、電池残量を表示する
- 日本式スカイカルチャー（japanese_misato-art）を既定とし、接続時に自動適用する
- 自己アップデート（GitHubリリース方式）、スリープ抑止、フロントライト減光
- 切断中は短い再接続プローブを間隔を延ばしながら自動で試み、画面操作は固まらない。切断中の操作は送信されず、その旨が表示される

## 画面

一般タブ:

![一般タブ](docs/images/general.png)

春タブ:

![春タブ](docs/images/spring.png)

夏タブ:

![夏タブ](docs/images/summer.png)

秋タブ:

![秋タブ](docs/images/autumn.png)

冬タブ:

![冬タブ](docs/images/winter.png)

天体タブ:

![天体タブ](docs/images/objects.png)

## 前提

- jailbreak済みKindle Paperwhite＋KOReader
- 同一LAN内にISCが稼働するホストPC（Stellarium Remote Control 8090、ISC Info Server 8091）
- 日本式星座線を使うには、ホスト側にISCがセットアップされ、japanese_misato-art スカイカルチャーが導入されている必要がある
- 8090/8091は認証なしで操作を受け付けるため、LAN外へ公開しないこと
- KindleのIPアドレスはDHCP予約等で固定を推奨する

## インストール

1. リリースの `iscremote.koplugin.zip` を展開し、`iscremote.koplugin` フォルダをKindleの `koreader/plugins/` へ置く。旧版がある場合は旧フォルダを削除してから置く。
2. KOReaderを再起動する。
3. メニューの「ISCリモコン」から開き、設定タブでホスト（名前とIPアドレス）を追加する。
4. 「接続テスト」で8090/8091の両方がOKになることを確認する。

## 使い方

タブを切り替えて操作する。ボタンはトグル式で、ONのものは反転表示になる。状態は定期的に自動取得し、一般タブと設定タブの更新アイコンでも再取得できる。切断中は最上部に未接続と理由が表示され、自動で再接続を試みる。更新アイコンを押すと待たずに再接続を試みる。閉じる場合は一般タブまたは設定タブの×アイコンを押す（確認ダイアログあり）。

自己アップデートは設定タブの「アップデート確認」から行う。反映にはKOReaderの再起動が必要である。

## ライセンス

GNU General Public License version 3（GPLv3、[LICENSE](LICENSE)）。

Copyright (C) 2026 Tatsuki Yonezawa
