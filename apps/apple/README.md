# FireTV • Apple向け実機検証版

SwiftUIとGoコアを使用するmacOS・iOS・iPadOS向けの検証用アプリ。Apple Silicon Mac、Go 1.27.5、Xcode 27.3でビルド確認済み。最低バージョンはmacOS 14、iOS 17。arm64のみ。

## ビルド

リポジトリのルートで実行。Goのコードを変更した場合も最初のビルド手順を繰り返す。生成したXCFrameworkはGitに含めない。

```sh
./scripts/build-apple-core.sh
open apps/apple/FireTV.xcodeproj
```

- SwiftADBは試験用に 1044bec に固定。初回はSwiftPMが依存関係を取得する。CLIのビルドには不要。
- 実機ではXcodeのApple Accountsに登録した開発チームを使用する。apps/apple/Local.xcconfig に DEVELOPMENT_TEAM = 自分のチームID を記載し、必要なら PRODUCT_BUNDLE_IDENTIFIER も設定する。このファイルはGit管理外。プロジェクトの署名画面を直接変更した場合は識別子をコミットしない。
- Macではスキーム「FireTV」、実行先「My Mac」を選び、⌘Rで起動する。起動時にテレビへの接続が始まるため、開発中は実機利用の範囲を先に確認する。ビルドだけなら⌘B。「自己診断」の7項目は合成データを使用する。
- macOS・iOS・iPadOSでは自動接続が初期状態で有効。信頼できるLANでローカルネットワークへのアクセスを許可する。Bonjourで前回のテレビを優先し、候補を絞れない場合は一覧から選ぶ。未検出時は手動接続で確認済みの直近のIPを利用できる。手入力はプライベートIPv4、ADBポートは5555。操作対象はTV-55Z95Aのモデル応答 AFTTOR001 に限定する。
- ADB鍵は端末ごとにキーチェーンに保存する。初回は自分のテレビとアプリの指紋が一致することを確認し、継続利用する場合はテレビで「常に許可」を選ぶ。MacとiPhoneは別々に承認する。未接続時に「自動接続」をオフにできる。「接続鍵と履歴を削除」はテレビ側の許可リストには影響しない。
- 自動試験は実機使用許可がある場合だけ使用する。起動時に FIRETV_HOST に対象IP、FIRETV_TEST に navigation を同時に渡すと接続後にホーム→右→左を実行する。ホームが前面でなければ後続を中止する。端末情報や起動引数は共有スキームに保存しない。

## 実機を使わないCIとローカル検証

Apple Silicon Macに `go.mod` 指定のGoと、macOS・iOS・iOS SimulatorのSDKを含むXcodeを用意し、リポジトリのルートで実行する。GitHub Actionsの [Apple workflow](../../.github/workflows/apple.yml) は [macos-26（arm64）](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md) のXcode 26.6で同じスクリプトを実行する。

```sh
# 既定は /Applications/Xcode.app。CIと同じ名前でインストールした場合は次の行を有効にする。
# export DEVELOPER_DIR=/Applications/Xcode_26.6.app/Contents/Developer
./scripts/check-apple.sh
```

1. Goコアとブリッジからarm64のXCFrameworkを毎回生成する（iOS、iOS Simulator、macOS）。
2. `Package.resolved` の依存を使い、macOSとiOS Simulator向けに署名なしでDebugビルドする。初回はパッケージ取得にネットワークが必要。開発チーム、Local.xcconfig、シミュレータの起動は不要。
3. 生成したmacOSライブラリに `App/Probe.swift` と `Tests/RunProbes.swift` をリンクし、アプリを起動せずに合成自己診断を実行する。実機用の環境変数は解除し、外部ADBは無効にする。成功時は `7/7 passed` を表示する。ビルド失敗、件数の不一致、診断の失敗・例外は非ゼロで終了する。

出力は各worktreeの `apps/apple/Frameworks/` と `apps/apple/build/` に置く。自動実行の対象はPRとmainへのpushのうち、Appleアプリ、ブリッジ、`internal/`、Goモジュール定義、スクリプト、Apple workflowまたはActionsロックに変更がある場合。既存のGo CIは独立して実行する。

## 構成

Goの internal/firetv が操作計画を作り、bridge/apple の非同期APIを経由してSwift側が要求を受け取る。制御情報はJSON、データは長さ付きバッファ。ジョブと要求の番号を照合して二重処理を防ぐ。通信中のキャンセルや結果不明時にはキーを自動再送しない。CLIは internal/adbexec を経由して外部adbを利用する。

現状は検証用で、通信中はポーリングを行う。SwiftADBのTLS処理の検証、通信中断時のリソース解放、各OSでの永続鍵の実機検証、本番向け配布は未完了。利用対象は管理下の信頼できるネットワークに限定する。SwiftADBを本番の依存とする判断は未決定。

## 実測 2026-12-16

物理iPhone（iOS 27.3）で、GoコアをリンクしたアプリからSwiftADBでVIERAに直接接続した。Macはビルド・起動・ログ取得と前面状態の独立確認に使用。キー操作の中継は行っていない。放送アプリからホームに移動し、UI AutomatorのフォーカスIDがホーム、映画、ホームの順に変化した。音量キーや決定キーは送っていない。実機でのPNG転送や長時間利用は今回の対象外。
