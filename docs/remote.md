# TV-55Z95A リモコンとADBの対応表

[Panasonicの機種別サポート](https://panasonic.jp/viera/products/TV-55Z95A/support.html)で公開されている[取扱説明書の8ページ](https://panasonic.jp/content/dam/panasonic/jp/ja/pim-assets/support/manual/000/000/002/407/920/000000002407920/tv_65_55z95a.pdf#page=8)で付属品番 **N2QBYA000078** を確認した。番号は[24ページのリモコン図](https://panasonic.jp/content/dam/panasonic/jp/ja/pim-assets/support/manual/000/000/002/407/920/000000002407920/tv_65_55z95a.pdf#page=24)に対応する。再生キーの効果は[ビエラ操作ガイドの外部機器操作](https://panasonic.jp/content/dam/panasonic/jp/ja/pim-assets/support/manual/000/000/003/959/176/000000003959176/tv_65zs9_65_55z95a_em.pdf#page=60)のように接続先にも依存する。

以下はCLIでADBを使う場合の対応表。Appleアプリでは同じボタンでも通信経路が異なるため、[HTTPSとADBの使い分け](../apps/apple/README.md#操作別の通信経路)を参照。

ADB欄の数字は `adb -s <target> shell input keyevent <数字>` の末尾。キーの意味は[Android KeyEvent](https://developer.android.com/reference/android/view/KeyEvent)に基づく候補。物理ボタンの存在はFire OSでのADB動作を保証しない。表の順に試す手順ではない。

- **実機確認済み** は実機で効果まで分かった操作。Go版の確認範囲は[検証メモ](devices.md)を参照。
- **コマンド送信のみ確認済み** は実機に送信した記録があり、効果が不明な操作。
- **未検証** は該当操作を実機で確認できていないもの。
- **非対応** は現行CLIから実行できない機能を示す。テレビ側の機能の有無とは別。
- **メーカー固有** はPanasonicのパッケージや物理ボタンに依存するもの。Android共通キーでも放送には対応チューナーが必要。

| 図 | 操作 | Go CLI | ADB候補 | 状況・注意 |
|---|---|---|---|---|
| 1 | 電源 | `power toggle` | 26 | 未検証。反転するため再送禁止 |
| 2 | マイアプリ | — | — | メーカー固有・非対応。登録先は端末ごとに異なる |
| 3 | 地上 / BS / CS | `terrestrial` / `bs` / `cs` | 236 / 238 / 239 | 未検証。既存の `tv` (170) はテレビ一般 |
| 3 | BS/CS 4K | `satellite_4k` | 237 | 実機で地デジからBS4Kへの切換を確認。CS4Kは未確認 |
| 4 | 1〜9 | `channel 1` 〜 `channel 9` | 8〜16 | 地上波1・2・6は実機確認済み。残りは未検証 |
| 4 | 10/0、11、12 | `channel 10` / `channel 11` / `channel 12` | 7 / 227 / 228 | 未検証。10は0キーの仮対応 |
| 5 | 消音 | `mute` | 164 | 未検証。解除も同じキー |
| 6 | チャンネル上下 | `channel_up` / `channel_down` | 166 / 167 | 未検証 |
| 7 | 青 / 赤 / 緑 / 黄 | `blue` / `red` / `green` / `yellow` | 186 / 183 / 184 / 185 | 未検証。画面によっては削除などに割り当てられる |
| 8 | d データ | `data` | 230 | 未検証 |
| 9 | 番組表 | `epg` | `livetv://showEpg` | 実機確認済み。Appleアプリはこのリンクを使用。従来の `guide` はキー172を送信し、表示は未確認 |
| 10・12 | 音声認識、マイク、ランプ | — | — | 非対応。音声の取り込みは行わない |
| 11 | 戻る | `back` | 4 | 未検証 |
| 13 | マイビエラ | `launch myviera` | `am start -n` | メーカー固有。ADBで前面への起動を確認 |
| 14 | 入力切換 | `input` | 178 | 未検証 |
| 15 | 音声切換 | `audio_track` | 222 | 未検証。放送の二か国語切換と一致するか不明 |
| 16 | 音量上下 | `volume_up` / `volume_down` | 24 / 25 | 未検証 |
| 17 | クイック設定 | `quick_settings` | 176 | 実機でクイック設定の前面表示を確認 |
| 18 | 画面表示 | `info` | 165 | 未検証 |
| 19 | 録画一覧 | `launch recordings` | `am start -n com.panasonic.dtv.recordinglist/.RecordingListActivity` | メーカー固有。直接起動とUI読取を実機確認済み |
| 20 | 上 / 下 / 左 / 右 / 決定 | `up` / `down` / `left` / `right` / `select` | 19 / 20 / 21 / 22 / 23 | 個別キーの効果は未検証 |
| 21・22 | サブメニュー / ホーム | `menu` / `home` | 82 / 3 | メニューは未検証。ホームは実機確認済み |
| 23 | 早戻し / 早送り | `rewind` / `fast_forward` | 89 / 90 | 未検証 |
| 23 | 録画のチャプター移動 | `chapter_prev` / `chapter_next` | KEYCODE_MEDIA_PREV_CHAPTER / KEYCODE_MEDIA_NEXT_CHAPTER | 録画再生中に現在の章の先頭に戻る動作と次の章に進む動作を利用者が目視確認 |
| 23 | 汎用の前後スキップ | `previous` / `next` | 88 / 87 | 未検証。前後の項目への移動候補 |
| 23 | 再生・一時停止 / 停止 | `play_pause` / `stop` | 85 / 86 | 未検証 |
| 23 | 1.3倍 / 30秒送り | `play` / `skip_30` | 126 / KEYCODE_MEDIA_PEEK_CHAPTER | VIERA録画再生中に利用者が両方の効果を目視確認。ほかのアプリの挙動は未確認 |
| 24 | Netflix / YouTube | `launch netflix` / `launch youtube` | `am start -n` と下記の別名 | Netflix直接起動は実機確認済み。YouTube Kidsの操作は確認済み、起動先は環境依存 |
| 24 | Prime Video、TVer、Hulu、ABEMA | `launch primevideo` / `launch tver` / `launch hulu` / `launch abema` | `am start -n` | 実機でActivity起動確認済み。サービスの利用可否は別 |
| 24 | U-NEXT、Disney+ | `launch unext` / `launch disneyplus` | `am start -n` | 起動先の解決を確認。起動は未検証 |

## 専用ボタン以外の操作

| Go CLI | ADB候補 | 状況 |
|---|---|---|
| `power` / `power on` / `power off` | `dumpsys power` の mWakefulness / 224 / 223 | Go版で同一操作の繰り返しを含め実機確認済み。ADBが切れた端末の起動は保証できない |
| `volume` / `volume N` | `cmd media_session volume --stream 3 --get` / `--set N --get` | Go版で絶対指定・読取を実機確認済み。応答が空なら dumpsys audio で確認 |
| `hdmi 1` 〜 `hdmi 4` | 243〜246 | 未検証 |
| `play` / `pause` | 126 / 127 | 未検証 |
| `skip_backward` / `skip_forward` | 273 / 272 | 未検証。秒数はアプリ依存 |
| `captions` | 175 | 未検証。字幕切換 |
| `launch live` | `am start -n com.panasonic.dtv.livetv/.MainActivity` | メーカー固有・ホームからの起動を実機確認済み |

アプリ別名はNetflixが `com.netflix.ninja/.MainActivity`、YouTubeが `com.amazon.firetv.youtube/dev.cobalt.app.MainActivity`。任意のパッケージやコンポーネントを引数に取らない。

音量の根拠はAndroid 11の[MediaShellCommand](https://android.googlesource.com/platform/prebuilts/fullsdk/sources/android-30/+/refs/heads/androidx-room-release/com/android/server/media/MediaShellCommand.java) と [VolumeCtrl](https://android.googlesource.com/platform/prebuilts/fullsdk/sources/android-30/+/refs/heads/androidx-room-release/com/android/server/media/VolumeCtrl.java)。Fire OSでの差異は検証メモを参照。
