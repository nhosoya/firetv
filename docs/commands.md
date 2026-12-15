# コマンドリファレンス

Go版の例。Python版（`./firetv`）はPhase 1のコマンドのみ。以下は独立した使用例。上から順に実行する必要はない。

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
| apps | 全パッケージと直接起動の別名 |
| ui | XMLからフォーカス、ラベル、放送バナー、録画行、再生情報とstatusを取得 |
| screenshot | Macの一時PNGのパスとstatus。0バイトは画像なし |
| inspect | ui、screenshot、statusを順に1度ずつ取得 |
| home / back / up / down / left / right / select | ホーム、戻る、十字キー、決定 |
| play / pause | 再生・一時停止の個別キー。アプリにより非対応 |
| tv / guide | テレビキー170、番組表キー172。後者は表示未確認 |
| channel 1〜12 / channel_up / channel_down | 数字キーまたは選局キー。放送アプリで使用。実測は数字1、2、6 |
| terrestrial / bs / cs | 地上デジタル・BS・CS。4K専用キーは未特定 |
| input / hdmi 1〜4 | 入力切換メニュー・HDMI直接指定 |
| menu / info / data | メニュー・情報表示・データ放送 |
| captions / audio_track | 字幕・音声トラック切換 |
| blue / red / green / yellow | 画面に応じたカラーキー。操作先を確認する |
| play_pause / stop / rewind / fast_forward | 再生一時停止切換・停止・早戻し・早送り |
| previous / next / skip_backward / skip_forward | 前後の項目・時間スキップ。秒数はアプリ依存 |
| launch youtube / netflix / recordings / live | 指定した別名のアプリのみ起動 |
| search '検索語' | YouTube検索URIの試行。プロフィール選択以降は未検証 |

操作後は既定で status。--after none / status / ui / screenshot / inspect で変更できる。--wait は操作後の待機秒数（既定0.8、0〜30）。--timeout は各ADB呼び出しの上限秒数（既定15、最大120）。複数回分の合計はこれを超える。設定は --target または FIRETV_TARGET に所有する対象テレビのプライベートIPv4:ポートを指定する。ADBは FIRETV_ADB でパス変更可。対象を探索しない。IP再割当て時には接続先を確認する。

出力は常にJSON（--json も可。ヘルプ・構文エラーは標準のテキスト）。終了値0はコマンド処理完了、1は取得・実行エラー、2は構文エラー。connected は操作前の接続確認結果。delivery が sent でもテレビでの効果は別途確認する。unknown は送信有無不明。自動再送せず、まず状態だけ確認する。起動時は foreground_matches を見る。status_error、ui_error、image_error は個別の失敗。inspect で image が null でも ui があれば利用できる。画像のみ要求して失敗した場合は終了値1でも他の状態を返す。画像がある場合も黒画面や一部分のみの場合がある。image.path は本人のみ読める一時ファイルで、不要になれば削除する。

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

Go版ではヘルプはstdout、構文エラーはstderr。実行失敗時もstdoutのJSONを読む。status取得失敗は常に終了値1。inspectはstatusに加えてUIと画像のいずれかがあれば成功する。--after none は操作後の待機も省略する。

## 電源と音量（Go版）

| コマンド | JSON・動作 |
|---|---|
| `power` | `power` に Android の awake / asleep / dreaming / dozing を返す。パネルの点灯状態や主電源とは異なる。接続不能や解析失敗はエラー |
| `power on` / `power off` / `power toggle` | 復帰・スリープ・反転。操作後にADBが切れる場合があるため既定は `--after none`。再送しない |
| `volume` | `volume` に stream、current、min、max を返す。ストリーム3の値で、テレビの表示や外部アンプの音量と異なる場合がある |
| `volume N` | 非負整数の絶対値。端末側が許容範囲を判定。同じ呼び出しで読み取った値を返す。反映確認には current を比較する |
| `volume_up` / `volume_down` / `mute` | 音量を1段階変更、または消音を反転。消音解除でも音が出る |

引数なしの power と volume は問い合わせのみで、追加のstatus取得は行わない。音量0だけではミュートと断定できない。電源操作、設定変更、音量を上げる操作の前には必ず利用者に確認する。実機確認状況は[リモコン対応表](remote.md)を参照。
