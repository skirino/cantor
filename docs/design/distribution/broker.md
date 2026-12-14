# broker の実装

対応する spec: [broker protocol](../../spec/distribution/broker-protocol.md)

brokerは、payloadの型や言語に依存せず、job状態、lease、routing、cancellationだけを扱う。実装量は大きくないと見込む。

現時点の想定: Cloudflare Workers上のTypeScriptで実装する。ただし、実装言語や実行基盤は要件ではなく、他の実装に置き換えられる。Cloudflareを使う場合の構成は[Cloudflare](../storage/cloudflare.md)を参照する。
