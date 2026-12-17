# broker の実装

対応する spec: [broker protocol](../../spec/distribution/broker-protocol.md)

brokerは、payloadの型や言語に依存せず、job状態、lease、routing、cancellationだけを扱う。実装量は大きくないと見込む。

現時点の想定: Cloudflare Workers上のTypeScriptで実装する。ただし、実装言語や実行基盤は要件ではなく、他の実装に置き換えられる。Cloudflareを使う場合の構成は[Cloudflare](../storage/cloudflare.md)を参照する。

## 最初の実装(local。`src/62_broker.u`)

仮置きであり、確定ではない。brokerは、Unisonで書いた別process(`cantor-broker`)で、TCPで待ち受ける。

```text
build tool ──submit(id, platform, request)──▶ broker ──run(id, request)──▶ worker
build tool ◀──result(id, response)────────── broker ◀──done(id, response)── worker
```

- **接続**: すべて、TCP(localhost)である。最初のframeで、役割を名乗る(`hello-client`、`hello-worker <platform id> <protocol version>`)。frameは、8 byteのbig-endianの長さ + 本体で、本体は、種類の印(text)で始まる。
- **opaque**: requestは、Action objectへの参照(CAS上のdigest)、responseは、ActionResultへの参照を含む。brokerは、どちらも解釈せず、そのまま中継する。
- **platform id**: `<platform>+<base environment>`(例: `macos-arm64+macos-15`)。workerは、自分のplatformと基盤の環境から作って申告する。build toolは、configurationのplatformと、worker側と同じ方法(`cantor.platform.baseEnvironment`)で決めた基盤の環境から作る。同じ値が、Action keyの`platform`にも入る(基盤が違えばkeyも違う)。基盤の環境: macOSはOSのmajor version(`macos-15`)、Linuxはcontainer imageのdigest(`CANTOR_BASE_ENVIRONMENT`。無ければ`unpinned`)。`CANTOR_BASE_ENVIRONMENT`は、どこでも検出より優先する。
- **protocol version**: `cantor.broker.protocolVersion`(今は1)。違うversionを名乗るworkerは、brokerが`rejected <理由>`を返して切断し、workerは、その理由でerrorになる。
- **routing**: jobは、platform idごとのqueueに入る。workerは、自分のplatform idのqueueから、1つずつjobを取る。workerが全員使用中なら、jobは待つ。
- **workerが1つも登録されていないplatform**: 待ち時間(既定10秒)の後も、登録がなければ、jobを失敗させる(`no worker is registered for platform ...`)。
- **workerの喪失**: jobの実行中にworkerが切れたら、そのjobは、失敗として返す(retryしない)。jobを渡す前に切れたら、jobをqueueへ戻す。
- **local pool**: build toolは、`cantor-broker`と、`-j N`個の`cantor-worker`を、子processとして起動する(brokerは、`cantor-worker`と同じdirectoryにあるものを使う)。brokerは、標準入力が閉じられると終了し、workerは、brokerとの接続が閉じられると終了する。build toolが、異常終了しても、残らない(workerが、実行中のActionは、その終了まで続く)。
- 複数のthreadから、同時に`call`できる(clientは、idでresponseを対応づける)。複数のworkerによる並行実行は、testで確認した。engineは、依存のないtargetを並行に実行する([コマンドと終了状態](../execution/cli.md))。

## 未実装

- lease、deadline、cancellation、retry。
- 認証。remoteのbroker(endpointの指定)。clientのprotocol versionの確認(今は、workerだけ)。remoteで、build toolが基盤の環境を知る方法(今は、local poolの前提で、build toolのhostと同じ)。
