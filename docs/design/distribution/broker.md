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
- **lease**: clientは、`submit`に猶予(秒)を含める。値は、Actionのtimeoutに30秒(`cantor.broker.leaseGrace`)を足したもの。brokerは、workerにjobを渡したときから数え、過ぎても応答がなければ、そのworkerの接続を閉じる。
- **workerの喪失とretry**: jobの実行中にworkerが切れた(または、leaseが切れた)ら、jobは、試行の回数を1つ増やして、queueへ戻る(最大`cantor.broker.maxAttempts` = 3回)。使い切ったら、`the worker was lost while running the job (3 attempts)`で失敗する。戻したjobに、workerが現れなければ、通常の待ち時間の後に失敗する。Actionの失敗(終了状態が0でない)は、responseとして返るため、retryしない。jobを渡す前に切れたら、試行を増やさずに、queueへ戻す。
- **取り消し**: workerは、jobを別のthreadで実行し、brokerとの接続を読み続ける。接続が閉じたら、実行中のcommandを止める(終了状態143、結果は、送り先が無いので捨てる)。build toolが終了すると、brokerが、標準入力の終了で止まり、workerの接続が閉じるため、実行中のActionも止まる(`scripts/interrupt_test.sh`)。commandが生成した子processは、止まらないことがある。
- **local pool**: build toolは、`cantor-broker`と、`-j N`個の`cantor-worker`を、子processとして起動する(brokerは、`cantor-worker`と同じdirectoryにあるものを使う)。brokerは、標準入力が閉じられると終了し、workerは、brokerとの接続が閉じられると終了する。build toolが、異常終了しても、残らない(実行中のActionも、上の取り消しで止まる)。
- 複数のthreadから、同時に`call`できる(clientは、idでresponseを対応づける)。複数のworkerによる並行実行は、testで確認した。engineは、依存のないtargetを並行に実行する([コマンドと終了状態](../execution/cli.md))。

## 未実装

- clientからの個別の取り消し(今は、接続が閉じたときだけ)。fail-fastで、実行中のActionを止めること。子processの回収。
- 認証。remoteのbroker(endpointの指定)。clientのprotocol versionの確認(今は、workerだけ)。remoteで、build toolが基盤の環境を知る方法(今は、local poolの前提で、build toolのhostと同じ)。
