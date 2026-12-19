# Tvia

[English](README.md) · [Appleアプリ](apps/apple/README.md) · [CLIの導入](#cliのインストール) · [CI](https://github.com/nhosoya/tvia/actions/workflows/ci.yml)

iPhone、iPad、MacやターミナルからFire TVを操作できます。SwiftUIのリモコンアプリとCLIはGoコアを共有しています。テレビ側に専用アプリを入れる必要はありません。

| 使い方 | 主な機能 | 接続方法 |
|---|---|---|
| [Appleアプリ](#appleアプリ) | 十字キー、音量調整、再生操作、アプリ起動 | 内蔵のADBクライアントと、PIN登録で使えるHTTPS |
| [`firetv` CLI](#cliのインストール) | キー送信、連続操作、画面や再生状態の取得。結果はJSONで出力 | PCの外部コマンド `adb` |

Appleアプリは現在、Fire OS 8搭載の **Panasonic VIERA TV-55Z95A**（機種コード `AFTTOR001`）を対象とした検証版です。CLIではほかのFire TVも指定できます。キーの動作、起動できるアプリ、画面取得の可否は機種によって異なります。

## Appleアプリ

mainにiOSアプリや共有コアなどの変更が入ると、同じコミットのGo CI（Linux・macOS）とApple CIの成功後にTestFlightの内部テストへ自動配布します。[配布条件・手動復旧・暗号化の申告](apps/apple/README.md#testflight内部テストへの配布ios)を参照してください。

1. [XcodeでTviaをビルド](apps/apple/README.md#ビルド)します。対象はmacOS 14以降、iOS・iPadOS 17以降です。テレビと端末を同じ信頼できるLANに接続します。
2. テレビでADBデバッグを有効にします。Bonjourでテレビを検出するか、プライベートIPv4アドレスを入力し、テレビとアプリの指紋を照合してから接続を許可します。**機種確認と状態取得には引き続きADBが必要です。** アプリにADBクライアントを内蔵しているので、iPhoneからはMacを介さずに操作できます。
3. 接続後に「…」→「HTTPSを登録」を選び、テレビに表示された4桁のPINを入力します。認証トークンとテレビの証明書の指紋は端末ごとにキーチェーンに保存されます。

**「接続済み · HTTPS」** では、十字キーとその長押し、決定・戻る・ホーム・メニュー、音量上下・消音、再生・一時停止、早戻し・早送り、配信アプリ8種類の起動にHTTPSを優先します。電源、音量の数値指定、停止、選局、録画操作などはADBを使います。

**「接続済み · ADB」** ではADBで操作できます。HTTPS登録済みなら保存した認証情報で再接続を試みます。サービスが応答しない場合、テレビの起動をADBで確認できたときだけDIALで自動起動を試みます。送達不明の操作をADBで再送することはありません。[登録と復旧の手順](apps/apple/README.md#httpsリモコン)

HTTPSは非公式の互換APIです。MacとiPhoneでPIN登録、アプリ再起動後の認証、左右移動を確認しました。ほかのHTTPS操作と自動復旧は実機検証が残っています。[検証記録](docs/devices.md#httpsリモコン) · [Goの独立した検証ツール](cmd/dialpoc/README.md)

## CLIのインストール

`firetv` はGoの単一バイナリです。AppleアプリでHTTPSを登録していても、CLIのテレビ操作はすべてADBを使います。CLI単体の開発にはXcodeは不要です。

**テレビの操作や状態取得には、PCに別途 `adb` が必要です。** `go install` では `adb` はインストールされません。`firetv --help` と `sequence` の `--dry-run` は `adb` なしでも使えます。

`adb version` で導入済みか確認できます。コマンドが見つからない場合は [Android SDK Platform-Tools](https://developer.android.com/tools/releases/platform-tools) をインストールしてください。macOSでHomebrewを使う場合は次のコマンドを実行します。

```sh
brew install --cask android-platform-tools
```

[必要なバージョンのGo](go.mod)を用意し、次のコマンドでCLIをインストールまたは更新します。

```sh
go install github.com/nhosoya/tvia/cmd/firetv@latest
```

Goのバイナリのインストール先をPATHに追加し、`firetv --help` で確認します。

## テレビに接続する

1. 所有するFire TVでADBデバッグを有効にし、PCとテレビを同じ信頼できるネットワークに接続します。
2. 下の例をテレビのプライベートIPv4アドレスとADBポートに置き換えます。テレビに接続許可の確認が表示されたらPCを承認し、もう一度 `firetv connect` を実行してください。

```sh
export FIRETV_TARGET='<TV_IP>:5555'
firetv connect
firetv app
```

コマンド実行時に指定先への接続を確認します。LAN内の機器は探索しません。`--target` でその実行だけ接続先を変えられます。adbは `FIRETV_ADB`、`/opt/homebrew/bin/adb`、PATHの順で探します。

## 状態を確認する

| コマンド | 取得内容 |
|---|---|
| `firetv app` | 前面のパッケージとActivity。素早く確認したいときに便利です |
| `firetv apps` | インストール済みパッケージと起動用の別名 |
| `firetv media` | アクティブなメディアセッション。動画タイトルが `description` に含まれることがあります |
| `firetv status` | 前面アプリとそのメディアセッション |
| `firetv observe` | AI向けのUI情報。必要な場合だけ一時PNGも取得します |
| `firetv overview` | statusに加え、電源、音量、判別できた場合はアプリの別名 |
| `firetv focus` / `firetv ui` | フォーカス中の要素、または画面上のラベルや選択位置 |
| `firetv screenshot` / `firetv inspect` | 一時PNGのパスと状態。inspectはUIも取得します |

UIや画像の取得には数秒かかることがあります。`--timings` でADB呼び出しごとの時間を確認できます。[jq](https://jqlang.org/) があれば `firetv overview --timings | jq '{power, package, volume, elapsed_ms}'` のように項目を絞れます。

**Panasonic VIERA** では `firetv broadcast` で選局直後の番組バナーを読み取れます。バナーが見つからないときは `null` です。録画一覧では `firetv ui` で表示範囲の行を取得できます。地上波や録画一覧で画像が空になる場合は、inspectの `ui` と `image_error` を確認してください。

### AIエージェントで画面を確認する

```sh
firetv observe --timings
```

`observation.method` が `ui` なら `observation.ui` を読みます。`screenshot` なら画像を扱えるAIで `observation.image.path` のローカルPNGを開いてください。CLIはOCRや画像の外部送信を行いません。使用後は画像を削除してください。画像を撮りたくない場合は `firetv ui` を使います。

単色画像は `image_error: uniform_image` で区別します。文字のないボタンで子要素からラベルを補った場合は `focus.text_source: descendant` を返します。`standby`、`unavailable`、選択先が不明な場合は操作を止めてください。AIが次の操作を判断する場合は `observe` を最後の手順にします。後続の手順があると、観測成功時に自動で実行されます。

## リモコン操作

以下は実際にテレビの画面を変えます。操作できる時間に、必要なものだけ実行してください。

```sh
firetv home --after app
firetv launch youtube --wait 2 --after status
```

### アプリの起動とディープリンク

`firetv launch ALIAS` には `youtube`、`netflix`、`primevideo`、`tver`、`unext`、`disneyplus`、`myviera`、`hulu`、`abema`、`silk`、`nordvpn`、`recordings`、`live` が使えます。`wait-app` と `assert-app` でも共通です。起動できるアプリは機種によって異なります。

次の例はアプリを開かずに、端末がリンクの処理先を見つけられるか確認します。IDは架空です。

```sh
firetv resolve youtube:abcDEF_1-23
firetv resolve netflix:12345678
firetv resolve netflix:watch:12345678
```

実際のIDを指定し、`resolve` を `open` に替えるとリンクを送信します。**YouTubeとNetflixのwatchリンクは再生が始まる可能性があります。** Netflixの通常の作品IDは詳細ページを指定します。処理先が見つかっても作品表示は保証されず、プロフィール選択やログインを求められる場合があります。

`firetv playback 'youtube:架空の動画'` で、キー入力をせずに[再生状態を推定](docs/commands.md#youtubeの再生推定)できます。結果は `likely_playing` または `unknown` です。新コマンドは合成データでのみ検証しています。

### 複数の操作を一括実行する

```sh
firetv sequence home right:3 --after focus --dry-run
```

全手順を検証し、ホーム1回と右方向3回の計4手順をJSONで表示します。ADBも接続先の設定も不要です。実際に操作するときだけ `--dry-run` を外してください。

次の例は実際に操作を送ります。

```sh
firetv sequence launch:youtube wait-app:youtube wait:1 --after focus
firetv sequence right:2 left --interval 0.3 --after ui
```

単独コマンドの引数は空白で、sequence内ではコロンで区切ります。`wait-app` は指定したアプリが前面になるまで待ちます。コンテンツの読み込み完了までは判定できません。最後の状態取得は `--after none` で省略できます。

### 操作の前に条件を確認する

`wait-*` は一致するまで待ち、`assert-*` は1回だけ確認して不一致なら停止します。アプリの別名（app）、画面の文字列（text）、フォーカス中の文字列（focus）やID（focus-id）を指定できます。`--timeout` はADBの実行時間を含む各条件の期限です。

```sh
firetv sequence launch:recordings wait-app:recordings wait-text:録画一覧 assert-focus-id:rec_list_focus --dry-run
```

VIERAの録画一覧が表示されるまで待ち、リストのフォーカスIDを確認する例です。判定結果と観測回数は steps の matched と attempts で確認できます。条件には `firetv ui` で取得できる文字列を使ってください。YouTubeの検証時はラベルが取得できず、文字列の待機がタイムアウトしました。[条件の詳細](docs/commands.md#条件付き待機と操作)

## 自動化するときの注意

- 実行結果は標準出力のJSONに返ります。終了コードは成功が `0`、実行・取得失敗が `1`、構文エラーが `2` です。構文エラーは標準エラー出力に表示します。
- `ok` と `delivery` を別々に確認してください。キー送信後の状態取得だけが失敗することがあります。タイムアウトや送達不明（`unknown`）の場合は、再実行の前に現状を確認してください。
- sequenceはエラーで停止し、完了済みの操作は取り消されません。`steps` と、最終結果の `final` または1始まりの参照番号 `final_step` を確認してください。選択位置を見て次の操作を決める場合は、その直前で手順を区切ります。
- 接続先や視聴内容、画像を公開せず、不要な一時画像は削除してください。

## 開発手順

```sh
git clone https://github.com/nhosoya/tvia.git
cd tvia
go build -o bin/firetv ./cmd/firetv
./bin/firetv --help
```

miseとCIは [go.mod](go.mod) の `go` 行からバージョンを読み取ります。リポジトリの直下で [mise.toml](mise.toml) を確認してから実行してください。

```sh
mise trust
mise install
mise exec -- go build -o bin/firetv ./cmd/firetv
```

GoがPATHにある状態で次のチェックを実行します。テストは偽のADBと合成データを使用し、実機には接続しません。

```sh
gofmt -l .
go mod tidy -diff
go vet ./...
go test ./...
```

引数と出力は `cmd/firetv`、機器の操作は `internal/firetv`、VIERA固有の解析は `panasonic.go` にまとめています。コマンドを変更するときはテストとドキュメントも更新してください。

[CI](.github/workflows/ci.yml) はLinuxとmacOSでテスト、ビルド、dry-runのJSON検証を行います。Linuxでは `go test -race -cover ./...` も実行します。[Dependabot](.github/dependabot.yml) は毎週月曜の日本時間9時にGoモジュールとGitHub Actionsの更新を確認します。Actionsを変更したら [gh actions-lock](https://github.com/github/gh-actions-lock) と `gh actions-lock --verify` を実行し、ワークフローとロックファイルをまとめてコミットしてください。

## 関連ドキュメント

[コマンドリファレンス](docs/commands.md) · [リモコン対応表](docs/remote.md) · [実機検証と計測結果](docs/devices.md) · [ロードマップ](docs/roadmap.md) · [エージェント向け開発方針](AGENTS.md)
