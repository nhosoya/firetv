# コマンドリファレンス

このページは外部の `adb` を使う `firetv` CLIのリファレンス。AppleアプリのHTTPS登録や自動復旧は[アプリの手順](../apps/apple/README.md#httpsリモコン)、DIALとHTTPSの単独検証は[`dialpoc`](../cmd/dialpoc/README.md)を参照。

以下は独立した使用例。上から順に実行する必要はない。

```sh
./bin/firetv status
./bin/firetv inspect
./bin/firetv launch recordings --wait 2 --after ui
./bin/firetv down --after ui
./bin/firetv tv --after ui
./bin/firetv channel 1 --wait 1.7 --after ui
./bin/firetv search 'シナぷしゅ' --wait 5 --after inspect
```

| コマンド | 内容 |
|---|---|
| connect | 接続を確認。未接続なら接続して再確認 |
| status | 前面ウィンドウ、再開中アプリ、前面のアクティブなメディアセッション |
| app | 前面の package、activity、source を軽量取得。wait-app でも同じ問い合わせを使用 |
| media | 前面以外も含むアクティブなセッションを package 付きで取得。description に動画タイトルが含まれる場合がある。空配列は不明 |
| `playback youtube:TITLE` | [YouTubeの再生推定](#youtubeの再生推定)。タイトルの一部を指定して1回観測 |
| overview | status に power、volume、起動用別名 app（不明ならnull）を追加。UIや画像は取得しない |
| focus | UI Automator のフォーカス要素と ui_package。要素がなければ focus はnull |
| broadcast | VIERAの一時バナーから放送局・番組名・時間などを取得。バナーなしはnull。番組表は対象外 |
| apps | 全パッケージと直接起動の別名 |
| ui | XMLからフォーカス、ラベル、放送バナー、録画行、再生情報とstatusを取得 |
| screenshot | Macの一時PNGのパスとstatus。0バイトは画像なし |
| observe | UIを優先し、情報が足りないときだけ画像を取得する |
| inspect | ui、screenshot、statusを順に1度ずつ取得 |
| home / back / up / down / left / right / select | ホーム、戻る、十字キー、決定 |
| play / pause | 再生・一時停止の個別キー。アプリにより非対応 |
| epg | Fire TVの番組表を `livetv://showEpg` で開く。引数なし。VIERAで表示を確認 |
| tv / guide | テレビキー170、番組表キー172。後者は表示未確認 |
| channel 1〜12 / channel_up / channel_down | 数字キーまたは選局キー。放送アプリで使用。実測は数字1、2、6 |
| satellite_4k / quick_settings | VIERAのBS/CS 4K切換とクイック設定の表示。設定値は変更しない |
| chapter_prev / chapter_next | VIERAの録画で現在のチャプターの先頭に戻る / 次のチャプターに進む。CLIでは録画再生画面を確認してから送信する |
| skip_30 | VIERA録画再生中の30秒送り。1.3倍再生は同じ画面で `play` を使う。CLIでは前面を自分で確認してから送信する |
| terrestrial / bs / cs | 地上デジタル・BS・CS |
| input / hdmi 1〜4 | 入力切換メニュー・HDMI直接指定 |
| menu / info / data | メニュー・情報表示・データ放送 |
| captions / audio_track | 字幕・音声トラック切換 |
| blue / red / green / yellow | 画面に応じたカラーキー。操作先を確認する |
| play_pause / stop / rewind / fast_forward | 再生一時停止切換・停止・早戻し・早送り |
| previous / next / skip_backward / skip_forward | 前後の項目・時間スキップ。秒数はアプリ依存 |
| launch ALIAS | youtube、netflix、primevideo、tver、unext、disneyplus、myviera、hulu、abema、silk、nordvpn、recordings、live のいずれかを起動 |
| resolve SERVICE:ID | 指定URLをアプリで開けるか、端末の登録情報を問い合わせる。アプリは起動しない |
| open SERVICE:ID | リンクの処理先を確認し、対象アプリにVIEW Intentを送る。再生が始まる場合がある |
| search '検索語' | YouTube検索URIの試行。プロフィール選択以降は未検証 |

操作後は既定で status。--after none / app / media / focus / broadcast / overview / observe / status / ui / screenshot / inspect で変更できる。--wait は操作後の待機秒数（既定0.8、0〜30）。--timeout は各ADB呼び出しの上限秒数（既定15、最大120）。複数回分の合計はこれを超える。設定は --target または FIRETV_TARGET に所有する対象テレビのプライベートIPv4:ポートを指定する。ADBは FIRETV_ADB でパス変更可。対象を探索しない。IP再割当て時には接続先を確認する。

出力は常にJSON（--json も可。ヘルプ・構文エラーは標準のテキスト）。終了値0はコマンド処理完了、1は取得・実行エラー、2は構文エラー。connected は操作前の接続確認結果。delivery が sent でもテレビでの効果は別途確認する。unknown は送信有無不明。自動再送せず、まず状態だけ確認する。launch の後に前面アプリを観測する場合は foreground_matches を見る。status_error、ui_error、image_error は個別の失敗。inspect で image が null でも ui があれば利用できる。画像のみ要求して失敗した場合は終了値1でも他の状態を返す。画像がある場合も黒画面や一部分のみの場合がある。image.path は本人のみ読める一時ファイルで、不要になれば削除する。

ui.recordings は表示範囲のみ。date はテレビ表示どおりで年なし、selected が選択行。グループ名のことがあり、決定のたびにタイトルを再確認する。ui.broadcast は一時バナー、ui.player は再生操作パネルから読む。ui.labels は最大80件。media はOS報告値であり、空配列は不明を意味する。取得は同時ではない。warning が出たら再取得し、見えない画面での決定、連打、購入、削除、予約・設定・アカウント変更はしない。メニューの決定キー自体は危険操作を判別しない。

## JSONの読み方

| フィールド | 意味 |
|---|---|
| ok / command / error | CLI処理の成否、コマンド名、失敗時の理由 |
| target / connected | 接続先と操作前の確認結果。接続先は公開しない |
| package / activity / source / resumed | 前面を優先し、取得不能なら再開中のActivityを採用 |
| media[] | 前面パッケージのactiveなセッション。state、code、position_ms、speed、descriptionは取得できた範囲。descriptionに動画タイトルを含むことがある |
| ui.focus / labels / count | 選択中要素、ラベル、ノード数。パスワード属性のあるノードの内容は除外 |
| ui.broadcast / recordings / player | VIERAのバナー、録画行、操作パネル。未取得時は空オブジェクトまたは空配列 |
| delivery / foreground_matches | 送信結果（sent、rejected、unknown）と起動後の前面一致。--after none では一致確認を行わない |

ヘルプはstdout、構文エラーはstderr。実行失敗時もstdoutのJSONを読む。status取得失敗は常に終了値1。inspectはstatusに加えてUIと画像のいずれかがあれば成功する。--after none は操作後の待機も省略する。

## アプリ起動とディープリンク

`launch` は登録済みのActivityを直接起動する。アプリの種類・バージョンによって起動先は異なる。`apps` の aliases はCLIが知っている別名で、対象端末へのインストールを保証しない。

`resolve` と `open` は次の形式だけを受け付ける。例のIDは架空で、作品の存在確認には使えない。

| 引数 | Androidに渡すURL |
|---|---|
| `youtube:abcDEF_1-23` | `https://www.youtube.com/watch?v=abcDEF_1-23` |
| `netflix:12345678` | `https://www.netflix.com/title/12345678` |
| `netflix:watch:12345678` | `https://www.netflix.com/watch/12345678` |

YouTubeは英数字とハイフン、アンダースコアからなる11文字。Netflixは先頭が0でない1〜12桁の数字。URLや任意のシェル引数は指定できない。

```sh
./bin/firetv resolve youtube:abcDEF_1-23
./bin/firetv resolve netflix:12345678
./bin/firetv resolve netflix:watch:12345678
./bin/firetv sequence open:youtube:abcDEF_1-23 wait-app:youtube --dry-run
```

- `resolve` はADBで `cmd package resolve-activity --brief` を実行し、対象アプリに限定した `android.intent.action.VIEW` の処理先を返す。正常時は resolved と component を確認する。該当なしや別パッケージの場合は終了値1で停止する。
- `open` は同じ照会に成功した場合のみ `am start` を1回実行する。ブラウザへの切り替えや決定キーの自動送信はしない。sequence の事前検証は構文だけで、端末への問い合わせはその手順の実行時に行う。
- `open netflix:12345678` は作品ページ、`open netflix:watch:12345678` は再生用リンク。YouTubeでも再生が始まる可能性がある。プロフィール選択、ログイン、視聴制限などはアプリ側の動作に従う。
- resolved はリンクの登録、delivery は送信、foreground_matches は前面アプリの一致を示す。作品の表示や再生を保証しない。対象機での[確認範囲](devices.md)を参照。

## YouTubeの再生推定

```sh
./bin/firetv playback 'youtube:架空の動画'
```

[Phase 6Aの比較結果](phase6a.md)をもとにした読み取り専用の推定。新コマンドは合成データで検証済み、実機未確認。リンク送信、キー入力、画像取得は行わない。TITLE は空白だけを除く1〜300文字で、改行不可。タイトルの照合は手元で行う。

| JSON | 読み方 |
|---|---|
| `package`, `resumed`, `foreground_matches` | 前面、再開中のパッケージ、前面がYouTubeか。前面不明なら一致は null |
| `active_sessions` | 前面に関係なく検出したYouTubeのアクティブセッション数。0でも停止とは限らない |
| `state`, `speed`, `position_ms` | 対象セッションが1件のときの報告値。速度0でも報告が playing なら保持する。位置の変化は要求しない |
| `title_matches` | 同じセッションの description の先頭300文字で、大文字小文字を区別して部分一致を確認。最初の「, 」より前を検索し、区切りを含む指定は先頭一致も許容する。セッションを絞れない場合や情報欠落時は null |
| `audio_started` | YouTubeのUIDに属する現行の音声プレイヤーのうち started の件数。履歴は除外。UIDや一覧を判読できなければ null |

前面がYouTubeで再開中アプリとの矛盾がなく、対象セッションが1件、タイトル一致、playing、速度が正、音声開始が1件以上のときだけ `playback` が `likely_playing` になる。他は `unknown`。各情報の取得時刻は異なる。広告、プレビュー、似たタイトルでも条件を満たすことがあり、無音や読み込み中は未確定になり得る。動画IDや画面上の再生成功は保証しない。

観測が完了すれば `unknown` でも終了値0。ADB失敗や応答の区切り欠落は終了値1。`sequence` の `playback:youtube:TITLE` も観測のみで、未確定でも後続に進む。結果を見て操作を決める場合はコマンドを分ける。

## 電源と音量

| コマンド | JSON・動作 |
|---|---|
| `power` | `power` に Android の awake / asleep / dreaming / dozing を返す。パネルの点灯状態や主電源とは異なる。接続不能や解析失敗はエラー |
| `power on` / `power off` / `power toggle` | 復帰・スリープ・反転。操作後にADBが切れる場合があるため既定は `--after none`。再送しない |
| `volume` | `volume` に stream、current、min、max を返す。ストリーム3の値で、テレビの表示や外部アンプの音量と異なる場合がある |
| `volume N` | 非負整数の絶対値。端末側が許容範囲を判定。変更後の値を取得し、指定値と異なる場合はエラーで停止する |
| `volume_up` / `volume_down` / `mute` | 音量を1段階変更、または消音を反転。消音解除でも音が出る |

引数なしの power と volume は問い合わせのみで、追加のstatus取得は行わない。音量コマンドが正常終了しても応答が空なら、変更を再送せず dumpsys audio の STREAM_MUSIC から値を取得する。Muted が取得できた場合は volume.muted も返す。音量0だけではミュートと断定できない。電源操作、設定変更、音量を上げる操作の前には必ず利用者に確認する。実機確認状況は[リモコン対応表](remote.md)を参照。

## sequence

`firetv sequence STEP... [--interval 秒] [--after 種類] [--wait 秒] [--timeout 秒] [--dry-run]`

```sh
./bin/firetv sequence power:on tv channel:5 volume:3 --dry-run
./bin/firetv sequence home right:3 select --interval 0.3 --dry-run
./bin/firetv sequence launch:youtube wait-app:youtube wait:2 ui --dry-run
./bin/firetv sequence tv channel:1 --after inspect --dry-run
```

`--dry-run` は接続先不要で、展開後の手順をJSONで返す。ADBは起動しない。実行するときだけ外す。実機の状態や音量範囲、アプリの有無は事前検証できない。

| 手順・オプション | 動作 |
|---|---|
| `command:arg` | 単独の `power on` は `power:on` にする。channel、volume、hdmi は値を指定。検索語に空白があれば `'search:検索 語'` のように引用する |
| `right:3` | 引数のないリモコンキーを正の整数回繰り返す。展開後は待機や観測を含めて全体で最大256手順 |
| `--interval 0.2` | 連続する操作の間隔。既定0.2秒、0〜30秒。繰り返しにも適用する。明示した待機や状態取得の前後には足さない |
| `wait:2` | その位置で2秒待つ。0〜30秒で小数可 |
| `wait-app:youtube` | launch と同じ別名を使い、前面パッケージが一致するまで約200ms間隔で確認。--timeout がこの手順全体の期限。コンテンツの読み込み完了までは判定しない |
| `observe` / `app` / `media` / `overview` / `focus` / `broadcast` / `status` / `ui` / `screenshot` / `inspect` / `volume` / `power` / `apps` | その時点の結果を手順内に記録。実行は自動で続く。内容を判断してから次の操作を選ぶ場合はそこでコマンドを分ける |
| `--after` | 最終観測。既定status。末尾が電源オフなら `--after none` 推奨 |
| `--wait` | 最後が操作で最終観測する場合だけ、その直前に待つ時間。既定0.8秒 |

全手順の検証後に接続を1回確認する。途中の再接続や操作の自動再送は行わない。接続維持と各操作の反映が前提で、電源復帰やアプリ遷移には追加の待機が必要な場合がある。

- `steps` は実行した順。展開後1始まりの `index`、`command`、必要なら `arg`、実行時は `ok`、`duration_ms`、送信時は `delivery` を含む。手順時間に操作間隔は含めない。全体の `duration_ms` は接続・待機・観測込み。
- 最終観測は `final` に格納する。最後の手順の観測で足りる場合は再取得せず `final_step` にその番号を返す。例えば末尾がuiで既定のstatusなら、ui手順内の状態を参照する。
- 実行エラーで終了値1。失敗した手順までの結果と `error` を返し、後続操作・最終観測は行わない。完了済みの操作は取り消されない。送達不明なら列全体を再実行しない。

## 取得範囲と計測

- 前面だけなら `app`、音量や電源も必要なら `overview`。後者は対象機で接続確認後のADB呼び出し1回で取得する。音量の形式が異なる機種では追加の問い合わせが発生する。各値の取得には時間差がある。
- `app` と `status` は前面が不明なら電源を確認する。asleep の場合は成功として power に asleep、package に null を返す。起動中に前面を特定できない場合やADB切断はエラー。
- `focus` と `broadcast` は返す情報を絞るが、XML取得には時間がかかる。両方必要なら `ui` を1回実行する。sequence の末尾が ui で --after focus の場合は final_step が指す手順の ui.focus を読む。
- `--timings` は処理開始からJSON出力前までの elapsed_ms と、ADB呼び出しごとの adb_calls（operation、duration_ms、ok）を追加する。呼び出し時間はプロセス起動、通信、端末処理、転送を含む。ok はADBプロセスの成否を表し、画面上の効果や解析成功は保証しない。

## observe の判定と出力

```sh
./bin/firetv observe
./bin/firetv right --after observe
./bin/firetv sequence launch:youtube wait-app:youtube --after observe
```

最初に status を取得し、アプリの別名を app に、判定結果を observation に返す。観測時にキー入力は行わない。アプリ名で取得方法を固定しない。

| observation.method | 終了値 | 読み方 |
|---|---|---|
| ui | 0 | observation.ui の labels、focus、recordings、broadcast、player を確認 |
| screenshot | 0 | observation.image.path の一時PNGをAI側で開く。取得できたUIも残す |
| standby | 0 | 前面不明で電源が asleep。UIと画像の取得を省略 |
| unavailable | 1 | 状態取得失敗、前面とUIのパッケージ不一致、またはUIと画像の両方が利用不能。後続手順を停止 |

- text_available はラベルの有無、focus_available はテキストかIDがあるフォーカス要素の有無。どちらもUI由来で、画像に写っている内容は判定しない。
- 両方が真、または録画行・放送バナー・再生パネルの情報がある場合は画像を撮らない。それ以外は画像を1回だけ試みる。失敗してもラベルか識別可能なフォーカスがあれば ui を返す。個別の取得失敗は observation.ui_error と observation.image_error を参照する。
- observe は単色のPNGを保存せず、image_error に uniform_image を返す。文字があれば ui に切り替え、文字もなければ unavailable で停止する。明示的な screenshot と inspect は従来どおりPNGを保存する。
- 画像は所有者のみ読み書きできる一時ファイル。黒い画像や一部しか映らない画像もあり得る。撮影を避けるには ui、常に両方を試すには inspect を使う。CLIはOCRを行わず、画像を外部送信しない。
- `--after observe` を指定した sequence では final.observation を確認する。最後の手順に observe を置いて結果を再利用した場合は final_step が指す手順の observation を読む。画面が変わる可能性があるため、選択先が不明なら決定しない。

## 条件付き待機と操作

`sequence` の中で、`wait-*` は一致するまで観測を繰り返し、`assert-*` はその場で1回だけ確認する。成功した場合に限り次の手順に進む。条件は後続の操作中に監視され続けるわけではない。

| 待機 | 1回の確認 | 一致条件 |
|---|---|---|
| `wait-app:live` | `assert-app:live` | 前面のパッケージが起動用別名と一致。別名は launch と共通 |
| `wait-text:録画一覧` | `assert-text:録画一覧` | UIのいずれかの要素のラベルが完全一致 |
| `wait-focus:キッズ` | `assert-focus:キッズ` | フォーカス中の要素のラベルが完全一致 |
| `wait-focus-id:rec_list_focus` | `assert-focus-id:rec_list_focus` | フォーカス中の要素の resource-id の末尾が完全一致 |

```sh
# 録画一覧の表示を待ち、リストにフォーカスがあることを確認する
./bin/firetv sequence launch:recordings wait-app:recordings wait-text:録画一覧 assert-focus-id:rec_list_focus --after focus

# 決定の前に、フォーカス中のラベルを新たに確認する手順をプレビュー
./bin/firetv sequence wait-text:キッズ assert-focus:キッズ select --dry-run
```

- ラベルは text、空なら content-desc を使う。大文字・小文字や空白を区別する。空白を含む場合は `'assert-focus:My Profile'` のように手順全体を引用する。条件の値は空白だけの文字列を除く1〜300文字。正規表現やシェルとして解釈しない。
- クリック可能なフォーカス要素に文字がなく、子孫に異なるラベルが1種類だけあれば focus.text に採用し、text_source に descendant を返す。別のクリック可能な要素やフォーカスを含む場合は推定しない。focus の文字列条件にも同じ規則を使う。
- UIの照合は出力の80件・300文字の切り詰め前に行う。パスワード属性のある要素と明示的に非表示の要素は除外する。フォーカス判定は focused が1件の場合のみ成功する。録画一覧のフォーカスIDだけでは選択した番組を特定できない。
- 各条件は新しく観測する。待機中は不一致の観測が終わってから200ms後に再確認する。`--timeout` は条件ごとの期限（既定15秒）で、ADBの実行時間も含む。UI取得には1回数秒かかることがある。末尾のアプリ判定に `--after app`、UI判定に `--after focus` を指定した場合は最後の観測を再利用する。
- JSONの各条件手順には matched、attempts、duration_ms と、取得できた前面アプリまたは UI の ui_package、focus、count が入る。失敗時の reason は mismatch（不一致）、timeout（期限切れ）、observation_error（通信・解析失敗）。失敗時は終了値1で停止し、後続操作と最終観測を省略する。操作は再送しない。
- 文字列が存在するだけでは、そこにフォーカスがあるとは限らない。画面は確認とキー送信の間にも変化し得る。購入・削除・設定変更などの判断を自動化しない。
