# Tvia • Apple向け実機検証版

SwiftUIとGoコアを使用するmacOS・iOS・iPadOS向けの検証用アプリ。Apple Silicon Mac、Go 1.27.5、Xcode 27.3でビルド確認済み。最低バージョンはmacOS 14、iOS 17。arm64のみ。

アプリ名は Tvia、バンドルIDは `com.nhosoya.tvia`。旧版の FireTV とは別のアプリとしてインストールされ、接続履歴やADB鍵は引き継がない。Xcodeのプロジェクト名とスキーム名は FireTV のまま。

## Apple CIとローカル検証

[Appleワークフロー](../../.github/workflows/apple.yml) はAppleアプリ、Goブリッジ、internal、Goモジュール、ビルドスクリプト、Apple CI設定とActionsロックの変更を含むPRとmainへのpushで実行する。Actions画面からも手動実行できる。CIはmacos-26、Xcode 26.6、go.mod指定のGoを使用する。

Apple Silicon Macでリポジトリのルートから同じ検証を実行する。Xcodeの場所は `DEVELOPER_DIR` で変更できる。初回はSwiftPMの依存取得にネットワーク接続が必要。

```sh
./scripts/check-apple.sh
```

XCFrameworkを再生成し、macOSとiOS Simulator向けのDebugビルドと、配布時と同じ `FireTV` スキームのiOS Releaseアーカイブを署名なしで作成する。アプリは起動しない。macOS上でConnectionTests（自己診断7項目を含む）、GuideTimeTests、HTTPSRemoteTests、RemoteActionTests、VIERATunerTestsを合成データで実行する。実機、署名用チーム、テレビの認証情報は不要。

新しいテストは `Tests/*Tests.swift` に置き、スクリプトの `case` にコンパイル手順を追加する。未登録のテストがあればCIは失敗する。

## TestFlight内部テストへの配布（iOS）

[配布ワークフロー](../../.github/workflows/testflight.yml) は、mainへのpush前後でアプリ本体・Xcode設定・Swift依存、Goブリッジ・共有コア・Goモジュール、ビルド・署名・アップロード用スクリプトに[差分](../../scripts/testflight-changes.sh)がある場合に自動配布する。PR、タグ、他ブランチ、文書・CLI・テストだけの変更では自動配布しない。

同じ実行の同じSHAでGo CI（Linux・macOS）とApple CIがすべて成功したら、配布枠を取得してmain先端と再比較する。新しい配布対象の変更があれば署名をスキップする。文書などの差分だけなら、検証済みの元のSHAを手動署名し、iOS Releaseを内部テスト専用でアップロードする。外部テストやApp Store審査への提出は行わない。自動・手動共通で同時に1件だけ実行し、実行中の配布を後続のpushで中断しない。ビルド番号は枠の取得後にUTC時刻から採番する（2026年初からの10秒単位の通算値を下から2桁ずつ区切り、先頭の数に2を加える）。

### 手動復旧

1. Actionsで失敗箇所と後続の配布状況を調べる。アップロード開始後ならApp Store ConnectのTvia（`com.nhosoya.tvia`）で受理済みか確認する。処理中・受理済みの場合は重ねて送信しない。
2. 原因を解消し、配布待ち・実行中のジョブがないこととmainの内容を確認する。**Actions → TestFlight → Run workflow** で `main` を選んで新規実行する。変更の種類を問わず両CIから実行する。古い実行の再試行ではアップロードしない。
3. App Store Connectで処理状況と内部テストグループへの割り当てを確認する。

### 輸出コンプライアンス

初回の1.0（1.1）は「② 標準暗号・フランス配信なし」で申告し、Apple APIで `usesNonExemptEncryption=false` を確認済み。この条件に基づき[Info.plistの入力](App/Bonjour.plist)に `ITSAppUsesNonExemptEncryption` を真偽値の `false` として明記し、Apple CIでiOS Releaseアーカイブ内の生成済みInfo.plistの型と値を検証する。暗号化の利用方法、依存ライブラリ、配布先（フランスを含む）を変更するときは、mainへのマージ前に申告内容とこの設定を再評価する。

### 署名設定

GitHub Environment `testflight` の変数 `APPLE_TEAM_ID` と次のSecretsを使う。Environmentの配布可能ブランチもmainに限定することを推奨する。

- 署名用の `APPLE_CERTIFICATE_BASE64`（秘密鍵を含むApple DistributionのP12）、`APPLE_CERTIFICATE_PASSWORD`、`APPLE_PROFILE_BASE64`（同じチーム・証明書・バンドルID用のApp Store Connectプロファイル）。
- アップロード用の `ASC_API_KEY_BASE64`（p8）、`ASC_KEY_ID`、`ASC_ISSUER_ID`。

OpenSSL 4で作成したP12はランナー上でmacOSが読み込める形式に一時変換する。署名情報、アーカイブ、配布ログは公開しない。失敗時も秘密値や生ログをPRやIssueに貼らない。

## ビルド

リポジトリのルートで実行。Goのコードを変更した場合も最初のビルド手順を繰り返す。生成したXCFrameworkはGitに含めない。

```sh
./scripts/build-apple-core.sh
open apps/apple/FireTV.xcodeproj
```

- SwiftADBは試験用に 1044bec に固定。初回はSwiftPMが依存関係を取得する。CLIのビルドには不要。
- 実機ではXcodeのApple Accountsに登録した開発チームを使用する。apps/apple/Local.xcconfig に DEVELOPMENT_TEAM = 自分のチームID を記載し、必要なら PRODUCT_BUNDLE_IDENTIFIER も設定する。このファイルはGit管理外。プロジェクトの署名画面を直接変更した場合は識別子をコミットしない。
- Macではスキーム「FireTV」、実行先「My Mac」を選び、⌘Rで起動する。起動時にテレビへの接続が始まるため、開発中は実機利用の範囲を先に確認する。ビルドだけなら⌘B。「自己診断」の7項目は合成データを使用する。
- macOS・iOS・iPadOSでは自動接続が初期状態で有効。信頼できるLANでローカルネットワークへのアクセスを許可する。起動・復帰時の接続方法は下記を参照。手入力はプライベートIPv4、ADBポートは5555。操作対象はTV-55Z95Aのモデル応答 AFTTOR001 に限定する。
- ADB鍵は端末ごとにキーチェーンに保存する。初回は自分のテレビとアプリの指紋が一致することを確認し、継続利用する場合はテレビで「常に許可」を選ぶ。MacとiPhoneは別々に承認する。未接続時に「自動接続」をオフにできる。「接続鍵と履歴を削除」はテレビ側の許可リストには影響しない。
- 自動試験は実機使用許可がある場合だけ使用する。起動時に FIRETV_HOST に対象IP、FIRETV_TEST に navigation を同時に渡すと接続後にホーム→右→左を実行する。ホームが前面でなければ後続を中止する。端末情報や起動引数は共有スキームに保存しない。

## 起動と再接続

- 起動直後からリモコンを表示する。テレビを確認するまで操作は無効で、接続前の入力は保存しない。登録済みならDIALとHTTPSを並行照合し、両方が一致した時点からHTTPSで操作できる。前面アプリは「…」から更新できる。
- 起動時はローカル起動設定の FIRETV_HOST を優先し、指定がなければ直近に機種を確認したIPだけに直接接続する。復帰時は利用可能なADB接続を再利用する。手動で中止・切断した場合は同じセッションの復帰時に接続しない。
- 前回IPへの自動接続と「再接続」はADB認証を2秒、通信開始から機種確認までを合計3秒で打ち切る。初回と、前回IPへの通信に失敗した場合にBonjourで最大3秒検索する。失敗したIPを自動で再試行しない。IPが変わったときは保存したBonjourの識別情報と一致する候補が一つだけなら接続する。候補を特定できない場合は「接続設定」で選ぶ。
- 「接続設定」から検索、履歴選択、IP入力、自動接続の変更ができる。再認証が必要な場合はここから手動で接続し、テレビと指紋を照合する。手動接続と初回認証には最大180秒を確保する。
- ローカルで TVIA_TIMING=1 を指定すると、並行照合完了、ADBへの切り替え開始、機種確認完了、必要時のADB接続などの所要時間を標準出力に出す。アプリ起動から初回描画までの時間は含まない。

### HTTPSとADBの切り替え

初回はADBで機種を確認し、登録済みHTTPSの認証後に同じIPからのDIAL通知を最長150秒間待つ。この間もリモコンは使用できる。従来のHTTPS登録はPINの再入力なしで移行できる。「…」の「DIAL登録済み」が目印。通知を受け取れなければ、次の接続でも従来のADBによる機種確認を行う。

次回の自動接続と「再接続」では、直近のIPで機器記述とHTTPS認証を並行して確認する。メーカー・型番・登録時のUDNと、証明書・認証済みstatusの両方が一致すれば「DIAL・HTTPS 照合済み」と表示し、ADBを接続しない。未登録、応答なし、約200msを超えた場合はADBによる確認へ移る。明示的な不一致は自動接続を止める。接続先とテレビを確認し、必要なら「接続設定」で手動接続して登録し直す。[照合条件と限界](../../docs/https-identity.md)を参照。

放送、録画、音量指定などADB専用の操作を選ぶと、その時点でADBを接続し機種を再確認する。接続待ちの操作は1件のみ。800msに間に合わなければ操作を破棄し、遅れてつながっても自動実行しない。前面アプリの更新と音量取得は読み取り専用なので最長約3秒待つ。「…」→「ADBに接続」で先に準備することもできる。

機種確認後、ADBを使う操作で通信断を検出しても、認証済みHTTPSが有効なら「接続済み · HTTPSのみ」で対応操作を続けられる。ADB専用操作は無効になる。自動接続が有効なら200ms後に同じIPへ1回だけADBの再接続を試す。「…」→「ADBに再接続」からも試せる。再度機種を確認し、一致しない場合は両経路を切断する。切断時の操作は再送しない。HTTPSのみでバックグラウンドに移った場合はセッションを終了する。

## HTTPSリモコン

1. ADBで機種を確認したら、画面上部の「…」から「HTTPSを登録」を選ぶ。テレビに表示されたTviaの4桁のPINを、数字の見える入力欄で確認して登録する。テレビに番号が出ずサービスが停止している場合は、接続メニューの「リモコンサービスを起動」を選ぶとDIALで起動できる。手動起動はスリープ中のテレビを復帰させることがある。
2. 登録後は接続時に保存済みトークンで状態を照会する。「接続済み · HTTPS」なら下表の対応操作にHTTPSを優先する。前回の応答から次のHTTPS操作まで100ms以上空ける。初回登録、手動接続、並行照合が成立しない場合にはADBによる機種確認が必要。
3. 登録がない場合や接続時にHTTPSが使えない場合は「接続済み · ADB」となる。HTTPSで操作を送った後に失敗した場合は、同じ操作をADBに送り直さない。送達不明なら画面を確認する。
4. 「HTTPS登録を解除」で現在のテレビの登録をこの端末から削除する。切断後の「接続鍵と履歴を削除」は全テレビのHTTPS登録も削除する。いずれもテレビ側の登録は変更しない。

### 保存済みのHTTPS接続の復旧

接続時、アプリを前面に戻したとき、Tviaからテレビを復帰させた後に保存済みトークンを確認する。HTTPSで操作を送って通信が失敗した場合も、送った操作を繰り返さず、待機中の入力を破棄して接続を確認する。テレビの画面を確認してから次の操作を行うこと。

- 接続失敗、タイムアウト、通信断の場合は状態を再照会する。再び失敗し、アプリが前面にあり、ADBの電源状態が明確に `Awake` の場合だけDIALでサービスを起動する。スリープ中や判定不能時には自動起動しない。DIALの自動起動は60秒間隔以上とする。
- サービス起動後は保存済みトークンで最大2回確認する。一時的な通信障害が続く場合は10秒後にもう一度だけ復旧を試す。手動切断やバックグラウンド移行で中止する。
- ADB接続中は「…」→「HTTPSに再接続（PIN不要）」からも試せる。認証拒否や証明書変更時は自動でPINを要求したり、保存済みの登録を削除したりしない。対象テレビを確認し、必要な場合のみ「HTTPSを再登録」を使う。

自動復旧は合成データで検証した。実機でのサービス停止からの復旧と、スリープ中の挙動は未確認。

### 操作別の通信経路

| 操作 | 「接続済み · HTTPS」のときの経路 |
|---|---|
| 十字キー、決定、戻る、ホーム、メニュー | HTTPS |
| 音量上下、消音 | HTTPSで単発のみ。音量の取得と数値指定はADB |
| 再生・一時停止、早戻し、早送り | HTTPS。停止はADBの停止専用キーを維持 |
| Prime Video、Netflix、TVer、U-NEXT、Hulu、ABEMA、Disney+、YouTube | HTTPSで既存の許可リストのパッケージを起動。起動直後の画面はアプリに依存 |
| 録画一覧、マイビエラ | ADBでActivityを指定 |
| 電源、放送、録画専用操作、前面アプリの確認など | ADB |

十字キーは350ms押し続けると長押しになる。押下から2秒を上限に、指を離す、アプリを離れる、切断するなどのタイミングで解放を試みる。押下後に通信が途切れた場合、解放が届く保証はない。長押し後に単発のキーを追加送信しない。

今回追加した音量、再生操作、配信アプリ起動、長押しUIは合成テストとビルドのみ。要求形式は[firetv-remote](https://github.com/ejq17/firetv-remote/blob/main/bridge.py)と[hms-firetv](https://github.com/hms-homelab/hms-firetv#fire-tv-protocol)を参考にした。早戻し・早送りは単発のscan要求を使う。再生位置の移動量やアプリごとの効果は未確認。停止は再生・一時停止の切替で代用すると一時停止中に再生を再開する可能性があるため、専用のAndroidキーを送る。

各端末のキーチェーンに、接続先IPv4ごとにトークンとサーバー証明書のSHA-256指紋をまとめて保存する。iCloud同期はしない。初回登録時に提示されたリーフ証明書を信頼するため、管理しているLANで対象テレビのPINを確認する。次回からは証明書が一致しなければトークンを送らない。IP変更時や証明書変更、認証失効時はテレビを確認して再登録する。非公式の互換APIを使うためファームウェア更新で挙動が変わる可能性がある。[Goの調査記録](../../cmd/dialpoc/README.md)も参照。CLIの認証や通信経路は変更していない。

### 検証

MacでSwiftの検証プログラムからPIN認証後にキーチェーンへ保存し、プロセス終了後に読み出して状態取得と右・左に成功した。さらに開発署名したTviaの検証ビルドでもPINなしで接続し、通常の操作処理からHTTPSで右・左を送信。ADBでホーム→映画→ホームのフォーカスを確認した。

iPhoneの検証ビルドでもSwiftUIでPINを入力して登録した。初回は複数の入力が重なり移動先の確認はできなかった。アプリを完全終了して別プロセスで再起動した後、PINなしで認証し、HTTPSで右・左を送信してホーム→映画→ホームの移動を確認した。通常版に上書きした後は起動まで確認した。左右以外のHTTPSキーの効果と、テレビ再起動後のトークンの有効性は未確認。

合成テストはapps/appleで実行する。実機やキーチェーンは使わない。

```sh
mkdir -p build
xcrun swiftc -swift-version 6 App/{ProgramGuide,RemoteAction,HTTPSRemote}.swift Tests/HTTPSRemoteTests.swift -o build/HTTPSRemoteTests
build/HTTPSRemoteTests
```

## 起動と接続の合成テスト

XCFramework生成後、リポジトリのルートから実行する。専用の一時的な設定と模擬したBonjour、ADB、HTTPSを使い、実機の鍵や接続先は使わない。自己診断7項目も実行する。

```sh
unset FIRETV_TARGET FIRETV_HOST FIRETV_TEST TVIA_TIMING
export FIRETV_ADB=/usr/bin/false
cd apps/apple
xcodebuild -project FireTV.xcodeproj -scheme FireTV -configuration Debug -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DD CODE_SIGNING_ALLOWED=NO build
d=build/DD/Build/Products/Debug
xcrun swiftc -swift-version 6 -D CONNECTION_TESTS -I "$d" -I "$d/include" -L "$d" -lFireTVCore -framework SystemConfiguration -lresolv "$d"/*.o App/*.swift Tests/ConnectionTests.swift -o build/ConnectionTests
build/ConnectionTests
```

## 構成

HTTPSの単一操作は `FTValidateHTTPS` でGoの許可リストと操作計画をSwift側の想定コマンドに照合する。引数の文字列は呼び出し中だけ参照し、戻り値が1のときだけHTTPSで送信する。ADBの接続確認やジョブ作成は行わない。ADB操作は従来どおり `FTStart` からGoの操作計画を実行し、`bridge/apple` の非同期APIを経由してSwift側が要求を受け取る。[FireTV.swift](App/FireTV.swift) が許可済みの操作と照合し、登録状態と操作に応じて [HTTPSRemote.swift](App/HTTPSRemote.swift) またはSwiftADBで送信する。制御情報はJSON、データは長さ付きバッファ。ジョブと要求の番号を照合して二重処理を防ぐ。通信中のキャンセルや結果不明時にはキーを自動再送しない。CLIは internal/adbexec を経由して外部adbを利用する。

現状は検証用で、通信中はポーリングを行う。SwiftADBのTLS処理の検証、通信中断時のリソース解放、各OSでの永続鍵の実機検証、本番向け配布は未完了。利用対象は管理下の信頼できるネットワークに限定する。SwiftADBを本番の依存とする判断は未決定。

## 実測 2026-12-16

物理iPhone（iOS 27.3）で、GoコアをリンクしたアプリからSwiftADBでVIERAに直接接続した。Macはビルド・起動・ログ取得と前面状態の独立確認に使用。キー操作の中継は行っていない。放送アプリからホームに移動し、UI AutomatorのフォーカスIDがホーム、映画、ホームの順に変化した。音量キーや決定キーは送っていない。実機でのPNG転送や長時間利用は今回の対象外。

## リモコンの検証

十字キー、録画操作、音量、チャンネル、番組表、視聴先は固定表示する。「テレビ」は地デジに切り替える。「選局」「操作」「アプリ」「その他」は手動で切り替える。OSが画面の分割領域を提供するときはその境界と余白を優先する。通常のウインドウでは幅に余裕のある横長なら左右、それ以外は上下に配置し、高さが足りないときはボタンから開く。付属リモコンと併用できるよう、視聴状態による自動切替は行わない。

「放送中の番組」は補助パネルの場所に表示し、選局後も開いたままにする。高さが限られる場合は一覧の下に十字キー、音量、チャンネル、戻る・ホーム・メニューを残す。

左右は方向キーを送り、移動時間は再生アプリによる。十字キーの左上は現在のチャプターの先頭、右上は次のチャプターへ移動する。チャプター移動、1.3倍、30秒送りは押した時点でVIERAの録画プレーヤーが前面のときだけ送信する。「操作」は十字キーと録画操作に加えて四色キーを表示する。色キーはタップで即時送信する。画面によって意味が異なるため、テレビの表示を確認する。「その他」には早戻し、再生・一時停止、停止、早送りもある。「選局」の4Kは衛星4K放送、歯車はクイック設定。「マイアプリ」は端末内に保存する。音声認識は付属リモコンを使う。

Goコアの生成後、リポジトリのルートから次の手順で数字キー、色キー、アプリ起動などの送信内容を検証できる。ブリッジには合成応答だけを返し、テレビに接続しない。

```sh
cd apps/apple
lib=Frameworks/FireTVCore.xcframework/macos-arm64
mkdir -p build
xcrun swiftc -swift-version 6 -I "$lib/Headers" -L "$lib" -lFireTVCore -framework SystemConfiguration -lresolv App/{ProgramGuide,RemoteAction,Probe}.swift Tests/RemoteActionTests.swift -o build/RemoteActionTests
build/RemoteActionTests
```
