# Phase 6A — 動画リンクとプロフィール画面の調査

目的は、リンク送信後の「選択待ち」「作品表示」「再生」「エラー」をどこまで区別できるか確かめること。対象は [TV-55Z95Aでの既存の検証](devices.md#動画リンクからの再生検証)。アプリや機種が異なる場合は再検証する。

## 先行実装の調査

[remote-control-tv](https://github.com/Hustawek/remote-control-tv/tree/055d18a2a0d9b221df9f7daa7cb387299aa24ff7) のコードを確認した。

- [Netflixの初期設定](https://github.com/Hustawek/remote-control-tv/blob/055d18a2a0d9b221df9f7daa7cb387299aa24ff7/src/cli/profiles.ts#L108-L136) は表示順に名前を手入力する。[選択処理](https://github.com/Hustawek/remote-control-tv/blob/055d18a2a0d9b221df9f7daa7cb387299aa24ff7/src/lib/profiles.ts#L14-L57) は登録順から移動量を計算し、端まで移動してから目的の位置で決定する。プロフィールIDはIntentに渡していない。
- [画面判定](https://github.com/Hustawek/remote-control-tv/blob/055d18a2a0d9b221df9f7daa7cb387299aa24ff7/src/lib/profiles.ts#L89-L109) はXMLに `playerContainer` があれば再生中と推定し、それ以外で `focused="true"` があれば選択可能と推定する。メニューやエラーでも成立し得る。プレイヤーの存在だけで再生を断定せず、匿名のフォーカスだけで決定しない。
- [アプリ定義](https://github.com/Hustawek/remote-control-tv/blob/055d18a2a0d9b221df9f7daa7cb387299aa24ff7/src/lib/apps.ts#L4-L25) ではログによる検出はPrime Video向け。YouTubeはAndroid TV版でプロフィール選択を行わない。Fire TVの `com.amazon.firetv.youtube` での実績には含めない。
- [couch-tvの報告](https://github.com/Seagey/couch-tv/blob/main/bridge/DEEPLINKS.md) でもNetflixのバックグラウンド滞在による挙動の違いがある。強制停止は今回の実験に含めない。プロセスが生存していれば、別アプリからの起動もコールドスタートとは呼ばない。

[AmazonのDeep Link仕様](https://developer.amazon.com/docs/fire-tv/deep-linking-featured-content) はアプリごとのIntentを前提とする。[YouTube Kids](https://support.google.com/youtubekids/answer/9618031) と [Netflix](https://help.netflix.com/en/node/322532375336036) の公式案内はテレビ画面での選択を説明している。今回確認した範囲ではFire TV版でプロフィールIDを受け取る公開パラメーターは見つからなかった。Activityの登録だけではExtrasの処理は分からない。

## オフラインでの再現

[合成データのテスト](../internal/firetv/playback_evidence_test.go) で以下を確認できる。

- 全画面Viewだけがフォーカスされているとき、名前を指定した `assert-focus` は失敗し、後続の決定を送らない。
- `ui.labels` が空でも、Goの `scanUI` はラベルなし・非フォーカスの可視ノードのIDを取得できる。実機のXMLにそのIDが含まれるかは別途調べる。
- 前面パッケージのセッションだけに絞っても、`playing` と速度0は両立する。生の報告値を保持し、再生成功の判定は分ける。

## 実機での比較手順

1. 今回の操作許可と対象を確認し、電源・音量・開始アプリを記録する。起動、再生の直前にも条件を確認する。プロフィールの決定、ログ消去、設定変更、タイムアウト時の再送は行わない。
2. 両アプリで起動前のプロセス有無、通常起動後、前面にいる状態でのリンク送信後を比較する。以前の放送画面からのリンク送信結果を参考にする。プロフィール選択済みの場合と選択待ちの場合を混同しない。
3. 前面のActivity、UIの件数と識別可能なフォーカス、プレイヤーIDの有無、対象アプリのセッションと音声を時系列で突き合わせる。画面の目視結果があれば別に記録する。プロフィール選択後の試験はその操作が許可された回に分ける。
4. [logcat](https://developer.android.com/tools/logcat) は端末が対応するオプションを確認し、対象プロセス・直近の試験時間に絞る。既知のイベント候補の件数だけを集計し、生ログ、ID、アカウント名、視聴履歴は残さない。ログが出ない場合や取得失敗は画面の否定材料にしない。
5. [dumpsys](https://developer.android.com/tools/dumpsys) の音声情報は [Android 11の実装](https://android.googlesource.com/platform/frameworks/base/+/android11-release/services/core/java/com/android/server/audio/PlaybackActivityMonitor.java) を参考に、現行プレイヤーと履歴を分けて対象UIDに絞る。プレビューや広告でも音は出る。[PlaybackState](https://developer.android.com/reference/android/media/session/PlaybackState) の速度、位置、タイトル一致、目視と併せて扱う。

## 次の実装に進む基準

- 同じ画面を複数回確認し、ホーム、選択画面、エラー画面で取り違えないことを調べる。状態を識別できない場合は `unknown`。自動決定には選択対象の確認も必要。
- 画面が読めないNetflixでは、手動でプロフィールを選んだ後に先のリンクが継続するかを最初に確認する。結果不明時は自動でリンクを再送しない。
- YouTubeでは既知の成功例とエラー例で観測値を比較し、プロフィール選択と作品の再生可否を別々に評価する。画像の解釈はCLIの外で行う。

## TV-55Z95Aでの比較結果（2026-12-16）

Fire OS 8.1.8.5、Netflix 13.2.5、YouTube 25.50.r1.v197.0。両アプリとも通常起動前からプロセスが存在した。通常起動後に同じアプリを前面にしたまま公開リンクを各1回送信した。各操作後に約3秒待ち、UI取得の前後で2回ずつ前面アプリのアクティブセッションと対象UIDの音声プレイヤーを確認した。プロフィールの決定、強制停止、画面撮影は行っていない。終了後に放送画面と音量2を確認した。

| 操作 | セッションの報告（2回とも同じ） | 対象UIDの started 件数 | mainログの候補語 |
|---|---|---:|---|
| Netflix 通常起動 | なし | 0 | 一致なし |
| Netflix クロースの watch リンク | なし | 0 | 4行中一致なし |
| YouTube 通常起動 | playing、速度1、位置15793ms | 1 | 145行で deep-link 2件 |
| YouTube Big Buck Bunny | タイトル部分一致、playing、速度0、位置0ms | 0 | 40行で deep-link 2件 |
| YouTube Twinkle Twinkle Little Star | タイトル部分一致、playing、速度1、位置647ms | 1 | 50行で deep-link 2件 |

- NetflixのUIは6ノード、ID付き4件、ラベルとフォーカスは0件。リンク送信直前と送信後に `gibbonMain` と `gibbon` があり、`playerContainer` は検出されなかった。先行OSSの条件ではどちらも選択待ちと識別できない。前回の目視結果を今回の画面判定に流用しない。
- YouTubeは全条件で16ノード、ID付き2件、フォーカス1件、ラベル0件。通常起動でも音声が始まったため、対象作品の確認にはタイトル照合も必要。前回の成功例とエラー例は今回も速度と音声で差が出た。位置の更新を必須にすると成功例まで除外するおそれがある。
- ログは操作直前の端末時刻（秒単位）から取得時まで、対象アプリのメインPIDとmainバッファに限定した。プロフィール選択、プレイヤー、バッファリング、再生開始・エラー、Intent関連の英語キーワードを集計。通常起動でも出る `deep-link` では特定のリンク処理も再生も証明できない。別プロセス、未調査の語、将来のバージョンは未評価。
- パッケージ登録にはYouTubeの `youtube` と play/search、Netflixの `netflix`、`nflx`、`cast`、`amzn` などがあった。調べたPath行にprofileはなく、独自スキームの挙動やプロフィール指定は未確認。

次はYouTubeで対象タイトル、前面アプリ、速度、対象UIDの音声を独立した観測値として返す。無音、広告、読込中、別作品の再開を考慮し、矛盾や情報不足は未確定にする。Netflixは今回の観測値から選択画面と他画面を区別できず、自動選択は保留。両アプリともコールドスタート、プロフィール選択直後の比較、手動での画面確認が残る。
