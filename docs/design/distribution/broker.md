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

- **接続**: すべて、TCP(localhost)である。最初のframeで、役割を名乗る(`hello-client`、`hello-worker <platform>`)。frameは、8 byteのbig-endianの長さ + 本体で、本体は、種類の印(text)で始まる。
- **opaque**: requestは、Action objectへの参照(CAS上のdigest)、responseは、ActionResultへの参照を含む。brokerは、どちらも解釈せず、そのまま中継する。
- **routing**: jobは、platformごとのqueueに入る。workerは、自分のplatformのqueueから、1つずつjobを取る。workerが全員使用中なら、jobは待つ。
- **workerが1つも登録されていないplatform**: 待ち時間(既定10秒)の後も、登録がなければ、jobを失敗させる(`no worker is registered for platform ...`)。
- **workerの喪失**: jobの実行中にworkerが切れたら、そのjobは、失敗として返す(retryしない)。jobを渡す前に切れたら、jobをqueueへ戻す。
- **local pool**: build toolは、`cantor-broker`と、`-j N`個の`cantor-worker`を、子processとして起動する(brokerは、`cantor-worker`と同じdirectoryにあるものを使う)。brokerは、標準入力が閉じられると終了し、workerは、brokerとの接続が閉じられると終了する。build toolが、異常終了しても、残らない(workerが、実行中のActionは、その終了まで続く)。
- 複数のthreadから、同時に`call`できる(clientは、idでresponseを対応づける)。複数のworkerによる並行実行は、testで確認した。engineは、まだ、依存のないtargetを並行に実行しない(逐次)。

## 未実装

- lease、deadline、cancellation、retry。
- 認証。remoteのbroker(endpointの指定)。worker側のplatform能力の申告(今は、起動の引数で指定)。
- engineの並行dispatch(`-j`は、workerの数だけを決める)。
