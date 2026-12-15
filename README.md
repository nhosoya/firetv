# firetv-cli

Panasonic VIERA TV-55Z95A を Mac から ADB で操作し、前面アプリ、放送バナー、録画一覧や画像を JSON で返す CLI。Python 3.9 以上の標準ライブラリと adb を使用。テレビ側にはアプリを追加しない。

## セットアップ

所有するテレビで ADB デバッグと Mac からの接続が許可されていることを確認する。Apple Silicon Mac で adb がなければ `brew install --cask android-platform-tools` を実行する。以下の例の IP は対象テレビのものに置き換える。接続先に既定値はない。

```sh
export FIRETV_TARGET=192.168.1.100:5555
./firetv connect
./firetv status
```

## CLI

ターミナルでこのフォルダを開いて使う。実行名を短くする場合はそのシェルで export PATH="$PWD:$PATH"。以下は独立した使用例。上から順に実行する必要はない。

```sh
./firetv status
./firetv inspect
./firetv launch recordings --wait 2 --after ui
./firetv down --after ui
./firetv tv --after ui
./firetv channel 1 --wait 1.7 --after ui
./firetv search 'シナぷしゅ' --wait 5 --after inspect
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
| channel 1〜9 / channel_up / channel_down | 数字キーまたは選局キー。放送アプリで使用。実測は数字1と2 |
| launch youtube / netflix / recordings / live | 指定した別名のアプリのみ起動 |
| search '検索語' | YouTube検索URIの試行。プロフィール選択以降は未検証 |

操作後は既定で status。--after none / status / ui / screenshot / inspect で変更できる。--wait は操作後の待機秒数（既定0.8、0〜30）。--timeout は各ADB呼び出しの上限秒数（既定15、最大120）。複数回分の合計はこれを超える。設定は --target または FIRETV_TARGET に所有する対象テレビのプライベートIPv4:ポートを指定する。ADBは FIRETV_ADB でパス変更可。対象を探索しない。IP再割当て時には接続先を確認する。

出力は常にJSON（--json も可。ヘルプ・構文エラーは標準のテキスト）。終了値0はコマンド処理完了、1は取得・実行エラー、2は構文エラー。connected は操作前の接続確認結果。delivery が sent でもテレビでの効果は別途確認する。unknown は送信有無不明。自動再送せず、まず状態だけ確認する。起動時は foreground_matches を見る。status_error、ui_error、image_error は個別の失敗。inspect で image が null でも ui があれば利用できる。画像のみ要求して失敗した場合は終了値1でも他の状態を返す。画像がある場合も黒画面や一部分のみの場合がある。image.path は本人のみ読める一時ファイルで、不要になれば削除する。

ui.recordings は表示範囲のみ。date はテレビ表示どおりで年なし、selected が選択行。グループ名のことがあり、決定のたびにタイトルを再確認する。ui.broadcast は一時バナー、ui.player は再生操作パネルから読む。ui.labels は最大80件。media はOS報告値であり、空配列は不明を意味する。取得は同時ではない。warning が出たら再取得し、見えない画面での決定、連打、購入、削除、予約・設定・アカウント変更はしない。メニューの決定キー自体は危険操作を判別しない。

## テスト

`python3 -m unittest -v` で実行。モックと合成XMLだけを使い、テレビへの通信は行わない。
