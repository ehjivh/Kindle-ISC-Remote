# Kindle ISC Remote

プラネタリウム投影中、解説者が手元に持ったKindle Paperwhiteから、Interstellar Console（ISC）経由でStellariumの星座線・星座絵・星座名・境界線と時間を操作するKOReaderプラグインである。横持ち・ダークテーマ既定、大きなボタン、LAN内・認証なしで使う。

仕様は [SPEC.md](SPEC.md) を参照。現在はv0.3.1（タブ式・日本式既定）で、接続・状態実測までは実機確認済み、タブ拡張分は実機未検証である。リポジトリは実機検証後に公開する。

## できること

画面はISC GUIを参考にしたタブ式（一般／春／夏／秋／冬／天体／設定）である。

- 一般タブ1ページ目: 星座線・星座名・境界線のON/OFF、星座絵Off／濃度1〜5（ISC GUI準拠 0.1〜0.5）、光害・太陽系ON/OFF、太陽系ON/OFF、太陽系OFF、時間の停止／再開、倍率×1/×10/×60/×300、±10分・±1時間、今夜20時、今へ戻す（倍率は変えない）
- 一般タブ2ページ目: 大気・霧・風景・方角・恒星名称・天の川光量・座標線（高度方位・黄道・赤道）・アステリズム名
- 春／夏／秋／冬タブ: 左側に星座線・星座名・星座絵・境界線のON/OFF、右側に季節別の個別星座（「座」は表示しない）、アステリズム（＊・二重枠）、季節の一等星（★、ISC GUIの星ラベル機構）を見出しで分けて配置し、全88・黄道12・全解除も置く。個別星座は学名と通称（Stellarium v25.1+）の両方を送る
- 天体タブ: 太陽系名称・軌道、惑星サイズ段階、DSO表示・カタログ選択・ヒント量・名称量
- 状態表示：最上部1行に接続記号・Stellarium内日時と倍率、右端に電池マークとパーセント。ホスト名・リモートID・スカイカルチャー・星座表示の出所は設定タブの診断表示で確認できる。日本式スカイカルチャー（japanese_misato-art、藤井結び）が既定で、接続時に自動適用する（接続ごとに1回まで）。適用後も日本式にならない場合は、ホストに未導入の可能性を設定タブに表示する
- ホストの複数登録・切替・削除、接続テスト（8090と8091のどちらが不通かを表示）
- 自己アップデート（GitHubリリース方式＋更新URL上書き方式）
- スリープ抑止、起動時のフロントライト減光と終了時復元

ISCの設定・ファイルは書き換えない。星座フラグの状態は、Kindleから送る短いスクリプトが結果ファイル `_tmp_iscremote_<ID>.isc.txt` を書き、ISC Info Server（8091）から読み戻す方式で取得する。ゲッターが使えない項目は想定状態表示にフォールバックし、その旨を画面に出す。

## 前提

- jailbreak済みKindle Paperwhite（PW3で開発）＋ KOReader
- 同一LAN内に、ISCが稼働するホストPC（Stellarium Remote Control 8090、ISC Info Server 8091）
- 8090/8091は認証なしで操作を受け付けるため、LAN外へ公開しないこと
- KindleのIPはDHCP予約等で固定を推奨する。IPが変わるとリモートID（最大9台）を消費するためである

## インストール（手動）

1. `iscremote.koplugin.zip` を展開し、`iscremote.koplugin` フォルダをKindleの `koreader/plugins/` へ置く。
2. KOReaderを再起動する。
3. メニューの「ISCリモコン」から開く。初回は設定画面でホスト（名前とIPアドレス）を追加する。
4. 「接続テスト」で8090/8091の両方がOKになることを確認する。

## 自己アップデート

設定画面の「アップデート確認」から行う。方式は2つある。

### GitHubリリース方式（公開後）

更新URLが空欄のとき、GitHubの最新リリースを確認し、`iscremote.koplugin.zip` をダウンロードして更新する。リポジトリがprivateの間は無認証で読めないため使えない。

### 更新URL上書き方式（検証中）

設定画面の「更新URL」に、LAN上で配信するzipの直リンクを指定する。版数確認のため、zipと同じ場所に版数だけを書いたテキストファイルも置く。

```
iscremote.koplugin.zip          ← プラグイン本体（zip内に iscremote.koplugin/ を含む）
iscremote.koplugin.zip.version  ← 中身は版数のみ。例: 0.2.0
```

配信は任意の静的HTTPサーバーでよい。例えばPC側で次を実行し、表示されたURLを設定する。

```
python3 -m http.server 8000
# 更新URLの例: http://192.168.0.10:8000/iscremote.koplugin.zip
```

更新時は展開後の `_meta.lua` の版数を照合し、旧版を `iscremote.koplugin.bak` へ退避してから差し替える。失敗しても現行版はそのまま残る。反映にはKOReaderの再起動が必要である。同じ版数の再インストールもこの方式では許可する（検証用）。

## 開発

ホスト側テスト（KOReader不要）:

```
lua5.1 tests/run_tests.lua   # 純粋ロジックの単体テスト
lua5.1 tests/mock_smoke.lua  # KOReaderモックでの起動・描画・状態適用
```

構成:

```
iscremote.koplugin/
  _meta.lua       名称・版数
  main.lua        画面・操作・自己アップデート
  isc_client.lua  HTTP通信（8090/8091、更新ダウンロード）
  iscremote_commands.lua    送信コードのホワイトリスト
  iscremote_logic.lua       純粋ロジック（解析・時刻計算・版数比較）
  iscremote_data.lua        季節別星座・アステリズム・学名/通称変換表（ISC GUIから抽出）
tests/            ホスト側テスト
SPEC.md           仕様書（決定事項と検証項目を含む）
```

## ライセンス

MIT License（[LICENSE](LICENSE)）。星座絵素材は同梱しないため、ISCの星座絵ライセンスには触れない。
