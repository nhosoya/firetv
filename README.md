# firetv-cli

PCからADB経由でFire TVを操作し、画面や再生状態をJSONで取得するCLI。Go版は標準ライブラリのみでビルドでき、実行時には外部の `adb` を使用する。テレビ側へのアプリ追加や常駐サービスは不要。

## ビルド

```sh
mise install
mise exec -- go build -o bin/firetv ./cmd/firetv
./bin/firetv --help
```

Go導入済みなら `go build -o bin/firetv ./cmd/firetv` だけでよい。リポジトリ直下の `./firetv` は移行前のPython版なので上書きしない。実行ファイルをPATHに入れる場合は `go install ./cmd/firetv` も利用できる。

## 複数操作を確認する

```sh
./bin/firetv sequence power:on tv channel:5 volume:3 --dry-run
```

接続なしで手順を検証し、JSONで表示する。実行時は対象と操作内容を確認してから `--dry-run` を外す。[繰り返し、待機、途中・最終状態の取得](docs/commands.md#sequencego版)も指定できる。

## 接続

所有するテレビでADBデバッグとPCからの接続を許可しておく。Macでadbがなければ `brew install --cask android-platform-tools` で導入できる。Go版は `FIRETV_ADB`、`/opt/homebrew/bin/adb`、PATH上の `adb` の順で参照する。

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

Go版をビルド後、リポジトリ直下で実行する。移行期間中の比較にはPython 3.9以上を使用する。実機、adb、接続先設定は不要。

```sh
gofmt -l cmd internal
go vet ./...
go test ./...
python3 -m unittest -v
python3 tests/compat.py
```

`tests/compat.py` は一時ディレクトリに偽のadbを作り、両実装のJSON、終了コード、ADB引数と順序を照合する。
