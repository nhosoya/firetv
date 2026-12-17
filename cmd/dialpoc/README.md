# Fire TV Remote の接続実験

Go標準ライブラリだけで、指定した1台にDIALとHTTPSで接続する独立コマンド。ADB、LAN探索、既存アプリの設定は使用しない。公式に公開された[DIAL](https://developer.amazon.com/docs/fire-tv/dial-integration)と、[FireTVRest](https://github.com/SLC-Josh/FireTVRest)および[hms-firetv](https://github.com/hms-homelab/hms-firetv)に記載の非公式な互換APIを利用する。機種や更新によって挙動が変わる可能性がある。

## Macで試す

信頼できるLANでテレビを起動し、安全に左右移動できるホーム画面を表示しておく。リポジトリのルートで対象のプライベートIPv4アドレスを入力する。

```sh
read -r TV_HOST
export TV_HOST
go run ./cmd/dialpoc probe
```

- `probe` はHTTP 8009のFireTVRemoteとHTTPS 8080のstatusをGETする。認証前の401・403は応答ありとして扱う。HTTPSがつながらず、DIALでFireTVRemoteが見つかった場合は、起動してよければ `go run ./cmd/dialpoc start` を1回実行し、数秒後に再度probeする。startはスリープ中のテレビを起こす可能性がある。
- `DIAL_PIN_DIALOG=1 go run ./cmd/dialpoc pair` はテレビにPINを表示し、Macのダイアログから認証して状態取得まで行う。
- 操作も試すならpairを省略し、`DIAL_PIN_DIALOG=1 go run ./cmd/dialpoc keys` を実行する。認証後に標準入力から `right` または `left` を1行ずつ入力する。画面を確認してから次の操作を入力し、`quit` で終了する。キーの自動再送はしない。

macOSのダイアログを使わない場合は標準入力の最初の行をPINとして読む。通常の端末では入力が見えるので注意。PINやトークンはファイルに保存せず、実行ごとにペアリングする。終了してもテレビ側の登録を削除する処理はない。HTTPのリダイレクトは追わない。HTTPSの自己署名証明書はプロセス内で最初に受け取った証明書に固定する。初回のなりすましは検知できない。常用前に登録時の本人確認、証明書とトークンの安全な永続化、失効処理が必要。

## TV-55Z95Aでの観測

起動中、初回のDIAL照会は200・stopped、HTTPSは接続失敗。起動要求は201、その後もDIALはstoppedだったが、HTTPSは未認証403、PIN表示・検証・認証済みstatusは各200。従ってstoppedだけで利用不可とは判定できない。

ホームで右、左の順に各1回送信。HTTPSは各200で148ms、113ms。ADBによる別途の読み取りで右送信後にランチャーのフォーカスIDが変化し、左送信後に元のIDに戻ったことを確認した。コマンドが表示する時間はリクエスト開始から応答本文の読み取りまで。画面反映時間やADBとの速度差は未計測。実機ではMacのダイアログとADB観測を外部から組み合わせた。ダイアログをGoに組み込んだ後の再ペアリングは未実施。

合成テストは `go test ./cmd/dialpoc` で実行する。通信はHTTPトランスポートのモックに置き換えている。
