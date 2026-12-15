# firetv-cli

[English](README.md) · [CI](https://github.com/nhosoya/firetv-cli/actions/workflows/ci.yml)

ターミナルからAndroid Debug Bridge（ADB）経由でFire TVを操作するCLIです。前面アプリの確認、リモコン操作、複数の操作と結果の確認をまとめて実行できます。結果はJSONで返すので、シェルスクリプトやAIエージェントからも使えます。

Goの単一バイナリから外部の `adb` を呼び出します。テレビ側に専用アプリは不要です。主な検証機はFire OS 8搭載のPanasonic VIERA TV-55Z95Aです。キー操作やアプリ起動、画像取得の挙動は機種によって異なります。

## インストール

### ビルド済みバイナリを使う

GoやGitは不要です。GitHubにサインインして [main のCI実行一覧](https://github.com/nhosoya/firetv-cli/actions/workflows/ci.yml?query=branch%3Amain+event%3Apush) を開き、最新のUbuntuジョブが成功した実行を選びます。**Artifacts** から **firetv-binaries** をダウンロードし、ZIPを展開してそのフォルダに移動してください。

認証済みのGitHub CLIでも取得できます。`RUN_ID` は選んだ実行のURLにある `/runs/` 直後の数字です。

```sh
gh run download RUN_ID -R nhosoya/firetv-cli -n firetv-binaries -D firetv-binaries
cd firetv-binaries
```

すべてのファイルのチェックサムが一致することを確認してください。以下はApple Silicon Macの例です。他の環境では `install` のファイル名を表から選びます。Linuxでは `shasum` の代わりに `sha256sum -c SHA256SUMS` も使えます。

| 環境（`uname -sm`） | ファイル |
|---|---|
| macOS (`Darwin arm64`) | `firetv-darwin-arm64` |
| macOS (`Darwin x86_64`) | `firetv-darwin-amd64` |
| Linux (`Linux x86_64`) | `firetv-linux-amd64` |
| Linux (`Linux aarch64`) | `firetv-linux-arm64` |

```sh
shasum -a 256 -c SHA256SUMS
mkdir -p "$HOME/.local/bin"
install -m 755 firetv-darwin-arm64 "$HOME/.local/bin/firetv"
export PATH="$HOME/.local/bin:$PATH"
firetv --help
```

次回以降も使うにはシェルの起動ファイルに上の `export` 行を追加します。CIの成果物には保存期限があります。macOS用バイナリはAppleの公証を受けていません。実行が制限される場合はソースからビルドしてください。

### ソースからビルドする

macOSまたはLinuxでGitと[必要なバージョンのGo](go.mod)を用意し、ソースからビルドします。

```sh
git clone https://github.com/nhosoya/firetv-cli.git
cd firetv-cli
go build -o bin/firetv ./cmd/firetv
export PATH="$PWD/bin:$PATH"
firetv --help
```

このPATH設定は現在のシェルで有効です。常用する場合は `go install ./cmd/firetv` を実行し、Goのバイナリのインストール先をPATHに追加してください。miseを使う場合は[開発手順](#開発手順)を参照してください。

## テレビに接続する

1. [Android SDK Platform-Tools](https://developer.android.com/tools/releases/platform-tools) をインストールします。macOSでHomebrewを使う場合は `brew install --cask android-platform-tools` を実行します。
2. 所有するFire TVでADBデバッグを有効にし、PCとテレビを同じ信頼できるネットワークに接続します。
3. 下の例をテレビのプライベートIPv4アドレスとADBポートに置き換えます。テレビに接続許可の確認が表示されたらPCを承認し、もう一度 `firetv connect` を実行してください。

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
| `firetv overview` | statusに加え、電源、音量、判別できた場合はアプリの別名 |
| `firetv focus` / `firetv ui` | フォーカス中の要素、または画面上のラベルや選択位置 |
| `firetv screenshot` / `firetv inspect` | 一時PNGのパスと状態。inspectはUIも取得します |

UIや画像の取得には数秒かかることがあります。`--timings` でADB呼び出しごとの時間を確認できます。[jq](https://jqlang.org/) があれば `firetv overview --timings | jq '{power, package, volume, elapsed_ms}'` のように項目を絞れます。

**Panasonic VIERA** では `firetv broadcast` で選局直後の番組バナーを読み取れます。バナーが見つからないときは `null` です。録画一覧では `firetv ui` で表示範囲の行を取得できます。地上波や録画一覧で画像が空になる場合は、inspectの `ui` と `image_error` を確認してください。

## リモコン操作

以下は実際にテレビの画面を変えます。操作できる時間に、必要なものだけ実行してください。

```sh
firetv home --after app
firetv launch youtube --wait 2 --after status
```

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

## 自動化するときの注意

- 実行結果は標準出力のJSONに返ります。終了コードは成功が `0`、実行・取得失敗が `1`、構文エラーが `2` です。構文エラーは標準エラー出力に表示します。
- `ok` と `delivery` を別々に確認してください。キー送信後の状態取得だけが失敗することがあります。タイムアウトや送達不明（`unknown`）の場合は、再実行の前に現状を確認してください。
- sequenceはエラーで停止し、完了済みの操作は取り消されません。`steps` と、最終結果の `final` または1始まりの参照番号 `final_step` を確認してください。選択位置を見て次の操作を決める場合は、その直前で手順を区切ります。
- 接続先や視聴内容、画像を公開せず、不要な一時画像は削除してください。

## 開発手順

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
