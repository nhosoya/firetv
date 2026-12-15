# firetv-cli

PCからADB経由でFire TVを操作し、画面や再生状態をJSONで取得するCLI。Goの標準ライブラリのみでビルドでき、実行時には外部の `adb` を使用する。テレビ側へのアプリ追加や常駐サービスは不要。

## ビルド

```sh
mise trust  # 初回のみ。mise.toml の内容を確認してから実行
mise install
mise exec -- go build -o bin/firetv ./cmd/firetv
./bin/firetv --help
```

`go.mod` の最低対応バージョンを満たすGoを導入済みなら `go build -o bin/firetv ./cmd/firetv` だけでよい。実行ファイルをPATHに入れる場合は `go install ./cmd/firetv` も利用できる。

## 複数操作を確認する

```sh
./bin/firetv sequence power:on tv channel:5 volume:3 --dry-run
```

接続なしで手順を検証し、JSONで表示する。実行時は対象と操作内容を確認してから `--dry-run` を外す。[繰り返し、待機、途中・最終状態の取得](docs/commands.md#sequence)も指定できる。

## 接続

所有するテレビでADBデバッグとPCからの接続を許可しておく。Macでadbがなければ `brew install --cask android-platform-tools` で導入できる。adbの実行ファイルは `FIRETV_ADB`、`/opt/homebrew/bin/adb`、PATH上の `adb` の順で参照する。

`FIRETV_TARGET` に対象のプライベートIPv4とポートを指定する。既定の接続先やLAN探索はない。以下はプレースホルダーを置き換え、テレビを利用できるときだけ実行する。

```sh
export FIRETV_TARGET='<TVのIPv4>:5555'
./bin/firetv status
```

操作前に対象と画面を確認する。JSONには接続先や視聴内容が含まれるため、実機の出力や画像を公開しない。操作がタイムアウトしたら再送せず状態を確認する。

- [コマンド、JSON、終了コード](docs/commands.md)
- [TV-55Z95A 付属リモコンとADBの対応表](docs/remote.md)
- [実機での確認状況と機種依存性](docs/devices.md)
- [移行方針、sequence設計、ロードマップ](docs/roadmap.md)
- [開発・実機操作のルール](AGENTS.md)

## 状態取得の使い分け

```sh
./bin/firetv app --timings
./bin/firetv media
./bin/firetv overview
./bin/firetv sequence app media --after none --timings
```

前面だけなら `app`、電源・音量・前面・再生状態なら `overview` を使う。UIや放送バナーが必要なら `ui`、画像も必要なら `inspect`。[実機の計測結果](docs/devices.md)も参照。

## オフラインテスト

リポジトリ直下で実行する。実機、adb、接続先設定は不要。

```sh
gofmt -l .
go mod tidy -diff
go vet ./...
go test ./...
```

`go test ./...` は偽のadbを使い、CLIのJSON、終了コード、ADB引数と呼び出し順序も検証する。

## CI

[GitHub Actions](https://github.com/nhosoya/firetv-cli/actions/workflows/ci.yml) は main へのpush、プルリクエスト、手動実行で動く。miseとCIはどちらも `go.mod` の `go` 行からGoのバージョンを読み取る。パッチ番号まで指定し、更新時は最低対応バージョンも変わる点に注意する。LinuxとmacOSで静的解析・テスト・ビルドを行い、ビルドしたCLIのヘルプと `sequence --dry-run` のJSONも確認する。

Linuxでは、フォーマットとモジュール定義の差分を検査し、`go test -race -cover ./...` でデータ競合とテストカバレッジを確認する。

Actionsの参照を変更したら、認証済みのGitHub CLIで次を実行する。ワークフローと `.github/workflows/actions.lock` の差分を確認し、まとめてコミットする。

```sh
gh extension install github/gh-actions-lock  # 初回のみ
gh actions-lock
gh actions-lock --verify
```

## 依存関係の更新

[Dependabot](.github/dependabot.yml) は毎週月曜の日本時間9時にGitHub ActionsとGoモジュールの更新を確認する。Actionsはまとめて1件の更新PRにする。PRでは `actions.lock` も確認し、必要に応じて上の手順で再生成する。Go本体やCIでインストールする `gh-actions-lock` の更新も別途確認する。
