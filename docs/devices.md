# 実機検証メモ

対象はPanasonic VIERA TV-55Z95A（Fire OS 8.1.8.5、Android 11、API 30）。既存の検証とGo版で確認できた内容を記録する。メーカー固有かどうかは動作確認の有無と別に記録する。

| 機能 | 適用範囲 | 確認状況 |
|---|---|---|
| ADBリモコン操作 | Androidキー、効果は機種依存 | 実機確認済み。個別キーの全件確認は未実施 |
| ホームの画像 | 共通のscreencap | 実機確認済み |
| 地上波・録画一覧の画像 | 対象機の当該画面 | 非対応（0バイト）。回避を試みない |
| 録画一覧、番組名、日付、選択行 | Panasonic固有のUI ID | 実機確認済み。表示範囲のみ |
| 放送局、番組名、放送時間 | Panasonic固有のバナー | 実機確認済み。選局直後のみ |
| 地上波1・2・6 | 数字キー、チューナー依存 | 実機確認済み。他の数字は未検証 |
| 番組表 | `epg` でFire TVの番組表リンクを開く | 同じADBコマンドでVIERAの番組表用UIと利用者の目視で表示を確認。キー172は表示未確認 |
| YouTube Kidsプロフィール選択と再生、Netflix起動 | アプリ依存 | 実機確認済み。検索URIの効果は未検証 |
| YouTube動画タイトル | media_session | 実機確認済み。再生状態はアプリによって不正確 |
| 絶対音量指定 | 対象機 | 実機確認済み。Go版でスタンバイ中の引き下げと読取を確認 |

[付属リモコンとADBの対応表](remote.md)に個別キーの確認状況を記載している。

## HTTPSリモコン

- [Appleアプリ](../apps/apple/README.md#検証)ではMacとiPhoneの検証ビルドでPIN認証とキーチェーンからの再認証に成功した。プロセスを再起動してもPINの再入力は不要だった。HTTPSで右・左を送信し、ADBでホーム→映画→ホームのフォーカス移動を確認した。
- [Goの比較実験](../cmd/dialpoc/README.md#方向キーの速度比較2026-12-17)では、単発の左右キー各方式8回の応答時間の中央値が外部adbで1,284.2ms、HTTPSで174.5msだった。外部adbのプロセス起動を含む。画面反映時間とAppleアプリ内のSwiftADBの所要時間は測っていない。
- HTTPSで3回続けて送ったとき、待ちなしでは3区間中1区間、応答後100ms待つと4区間中4区間で3項目移動した。HTTP成功だけでは移動回数を判定できない。Goの実験では右長押しも確認したが、Appleアプリの長押しUI、音量・再生・アプリ起動のHTTPS経路、自動復旧は実機未検証。

## Go版の実機検証

- スタンバイ中もADBに接続できる状態で、sequence による電源状態取得、復帰、再スリープを確認。Androidの報告値は asleep → awake → asleep。追加検証では awake の状態で power on を送っても awake、asleep の状態で power off を送っても asleep を維持した。ADB切断時の挙動は未検証。
- cmd media_session volume は正常終了でも値を出力しないため、dumpsys audio の STREAM_MUSIC 内の streamVolume を参照。変更後に別途読み直し、復帰中と再スリープ後も指定値を確認した。
- 復帰後に同一sequenceで計測した手順時間は status 約1.1秒、inspect 約7.2秒（各1回、接続確認を除く）。地上波の画像は zero_bytes。UIのフォーカスは取得できたが、放送バナーはこの時点では取得できなかった。

### 画面遷移と状態取得

- スタンバイ中は power、volume、apps が成功しても、前面ウィンドウがない場合がある。Phase 4で追加した asleep 時の status 応答はモック検証済み。電源の確認には `power` を使う。
- 放送画面から `guide` を送信し、1秒待って `inspect` を実行。前面は放送アプリのままで、画像は0バイト、UIラベルは0件。番組表が表示されたかは判別できなかった。
- `launch:recordings wait-app:recordings` で録画一覧の前面化を確認。0.6秒待った後の `inspect` では画像が0バイトでも録画行とフォーカスを取得できた。
- 録画一覧から `home` でホームに移り、PNGとUIを取得した。`launch:live wait-app:live` で放送アプリが再び前面になった。

## Phase 4 の計測

TV-55Z95A、Apple Silicon Mac、ADB接続済み、放送アプリが前面の状態で計測した。単位はms。p95は小さい順に並べて上位95%の位置を切り上げた値で、10回の場合は最大値となる。別のネットワークや起動直後は変動する。

| 計測対象 | 回数 | 中央値 | p95 |
|---|---:|---:|---:|
| Go版 --help のプロセス起動から終了（初回除外） | 20 | 2.5 | 2.9 |
| app | 10 | 93 | 102 |
| media | 10 | 86.5 | 99 |
| status | 10 | 296.5 | 347 |
| overview | 10 | 687 | 802 |

下4行は `sequence app status media overview --after none --timings` の手順時間。接続確認とCLI起動を除く。前面確認だけなら app が status より約69%短かった。media はセッションがない場合の結果で、動画タイトルの実機再検証は行っていない。

### ADB往復とテレビ側処理の内訳

別の試行で、同じシェル処理をテレビ側の date で挟み、Mac側でもプロセスの経過時間を計測した。各10回。計時用コマンド自体の負荷があるため上表とは区別する。

| 処理 | Mac側の中央値 / p95 | テレビ側の中央値 / p95 |
|---|---:|---:|
| true | 114 / 182 | 28.5 / 33 |
| app相当 | 155.5 / 165 | 75.5 / 86 |
| status相当 | 344 / 428 | 264.5 / 321 |

差分はADB起動、通信、転送などを含む。純粋なネットワーク遅延は未分離。合成データによる `go test -bench=. ./internal/firetv` では最小のUIと前面情報の解析は各数マイクロ秒以内。

### UIと番組情報

地上波での inspect は1回の計測で3474ms。UI Automatorが2530ms、画像取得が541ms（0バイト）、statusが401msだった。focus は2614ms、broadcast は2557msで、後者ではバナーが出ておらずnullだった。標準TV Providerの公開番組クエリで参照できた行は0件。テレビ入力サービスのダンプでも番組名やIDを確認できず、番組表の内容取得は引き続き未解決。

## Phase 5 の実機検証

放送アプリの assert-app に成功後、録画一覧を起動し、wait-app、wait-focus-id、assert-focus-id、assert-text を確認した。録画一覧のリストに対応するIDは `rec_list_focus`。存在しないIDを指定した assert-focus-id は不一致となり、次の app は実行されなかった。録画の選択・再生や削除は行っていない。放送アプリへの復帰後も wait-app と assert-app に成功した。文字列によるフォーカス判定と再試行・期限切れはモックで検証した。

### YouTubeの条件判定

YouTubeを直接起動し、`wait-app:youtube` に成功した。UI Automatorでは16要素、ラベル0件で、フォーカス要素の文字列とIDも空だった。`wait-text:キッズ` は15秒でタイムアウトし、後続のフォーカス判定には進まなかった。決定キーは送信していない。画面上に該当の文字列があったかは未確認。過去のプロフィール選択成功と、UIの文字列を条件にした操作の可否は区別する。

### YouTubeのプロフィール選択画面での追加検証

TV-55Z95A、Fire OS 8.1.8.5、YouTube 25.50.r1.v197.0 で実施。画面を画像で確認し、右へ1回、左へ1回移動した。プロフィールの決定や動画再生は行っていない。

| 観測方法 | 結果 |
|---|---|
| ADB screencap | 移動前、右移動後、左移動後の3枚で選択枠が1番目 → 2番目 → 1番目と移動。子ども用プロフィールには英語のサービス名が表示された |
| uiautomator dump | 通常と --verbose は16ノード、--compressed は11ノード、--windows は16ノード。全形式で text と content-desc は空。通常のXMLは右移動前後で同一 |
| フォーカス | 全画面の android.view.View 1件。選択中のプロフィールの名前・ID・位置は取れず、実際に表示された名前での assert-text も不一致 |
| uiautomator events | 監視開始時のウィンドウと全画面Viewのイベントのみ。左右移動によるプロフィールの通知は確認できなかった。放送アプリへ戻すと画面遷移とフォーカスの通知を受信 |
| dumpsys | activity top、accessibility、window displays、media_session、input_method に対象名はなく、右移動前後のフォーカス関連行も同じ。YouTubeのActivityにはVideoSurfaceViewが存在した |

この端末のヘルプに --windows の記載はなかったが、実行すると displays をルートとするXMLを得た。通常のCLIが読む hierarchy 形式とは異なる。アプリや画面が異なれば結果も変わるため、YouTube全体には一般化しない。

#### 画像から分かること

- 画像を扱えるエージェントは `firetv screenshot` の `image.path` を開き、名前と選択枠を合わせて判断できる。画像だけで操作先を確定できない場合は決定を送らない。
- MacのVisionで対象名は3枚すべてで完全一致した。別のプロフィールが選択中でも名前は見える。今回の処理時間は初回約12.6秒、同一プロセス内の残り2回は各約0.1秒。
- この画面の配置に合わせ、各アイコンの外周を360方向から調べた。白い枠を全方向に検出した位置は各画像で1か所だけで、目視と一致した。別解像度・配置・テーマでの精度は未検証。

画像解析は一時的な実験に限定した。CLIの wait-text や assert-focus は引き続きUI Automatorを参照する。実機画像やプロフィール名をテストデータに含めない。

### observe の自動判定

TV-55Z95Aで対象アプリの前面化を確認後、`firetv observe --timings` を各1回実行した。両方とも終了コードは0。時間には接続確認を含み、アプリの起動・待機は含まない。

| 画面 | method | text_available | focus_available | 所要時間 |
|---|---|---|---|---:|
| YouTube | screenshot | false | false | 5.24秒 |
| 録画一覧 | ui | true | true | 3.23秒 |

YouTubeでは16ノード、ラベル0件のため画像取得に切り替わった。返されたパスのPNGは1920×1080、権限は0600。UI取得に2430ms、画像取得に2523msかかった。録画一覧では7行すべてのタイトルと日付、選択中の1行を取得した。adb_calls に screencap が含まれないことも確認した。

### Netflix 起動後の observe

TV-55Z95Aで `launch:netflix`、`wait-app:netflix`、`assert-app:netflix` に成功した。別々の試行で前面化から6秒後と20秒後に `observe --timings` を実行し、いずれもUIは6ノード、ラベル0件、識別可能なフォーカスなし、画像は `zero_bytes` だった。結果は `method: unavailable`、終了値1で、観測時間は順に2876ms、2871ms。前面アプリは確認できるが画面の内容は判別できない。プロフィール選択や動画再生は行っておらず、他の画面での取得可否や画像が空になる原因は未確認。

### その他のアプリでの observe

TV-55Z95A上の起動用ActivityをADBから直接開き、`observe --timings` を実行した。以下は起動後の特定画面に限った結果で、CLIの起動用別名や動画再生中の対応を示すものではない。観測時間に起動後の待機は含まない。

| アプリ | 起動後の待機 | method | UIラベル数 | 観測時間 | 確認できたこと |
|---|---:|---|---:|---:|---|
| Prime Video | 15秒 | screenshot | 0 | 6.29秒 | 非単色のPNG。フォーカス要素にはIDのみ |
| TVer | 6秒 | ui | 8 | 4.32秒 | フォーカスの文字列を取得。観測中にActivityが遷移 |
| Hulu | 15秒 | screenshot | 0 | 3.26秒 | PNGは暗い単色で、表示内容を判断できなかった |
| Silk | 11秒 | ui | 11 | 3.90秒 | フォーカスの文字列を取得。任意のWebページの読取は未検証 |
| NordVPN | 11秒 | screenshot | 27 | 4.85秒 | フォーカスは文字のない親要素。ボタン名は子要素に存在 |

`method: screenshot` はPNGの取得成功を示す。画面の内容が判別できるとは限らない。画像が単色の場合は決定キーなどの操作に進まない。

### 起動用Activityとディープリンクの照会

TV-55Z95Aで `apps` の10個の別名すべてについて、対応Activityの登録を確認した。YouTube（25.50.r1.v197.0）とNetflix（13.2.5）では以下の公開HTTPSリンクを、対象パッケージに限定したVIEW Intentとして照会した。

| CLIの引数形式 | 端末が返したActivity |
|---|---|
| `youtube:VIDEO_ID` | `com.amazon.firetv.youtube/dev.cobalt.app.MainActivity` |
| `netflix:TITLE_ID` | `com.netflix.ninja/.MainActivity` |
| `netflix:watch:VIDEO_ID` | `com.netflix.ninja/.MainActivity` |

この照会ではダミーIDを使用した。実際の再生テストは次節に記載する。単色PNGの検出とフォーカス中の親要素へのラベル補完は、先の実機調査を基に合成データで検証した。

### 動画リンクからの再生検証

TV-55Z95Aで放送画面から `open` と `wait-app` を使用した。プロフィールの選択や設定変更は行っていない。

| 送信したリンク | 結果 |
|---|---|
| YouTube [Twinkle Twinkle Little Star](https://www.youtube.com/watch?v=yCjJyiqpAuU) | Intentだけで再生開始。タイトル一致、オープニング映像、速度1、アプリの音声出力を確認 |
| YouTube [Big Buck Bunny](https://www.youtube.com/watch?v=aqz-KE-bpKQ) | タイトルとサムネイルは一致したが、再生不可のエラーを表示。再生キーでも進まなかった。原因未特定 |
| Netflix [クロース](https://www.netflix.com/jp/title/80183187) の watch リンク | アプリが開き、目視ではプロフィール選択で停止。前面のアクティブなメディアセッションは空。プロフィール選択後の挙動は未検証 |

YouTubeではエラー時も state が playing だったが、position_ms は0、speed は0だった。再生開始を確認した動画でも複数回の照会で position_ms は1887のままだった。アプリの前面化、単独の再生状態や位置だけでは再生の成否を断定できない。
