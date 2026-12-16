> **この文書は、過去の記録である。** brokerを入れていない最初の接続(pipe)は、brokerを使う構成に置き換えた。現在の構成は、[brokerの実装](../distribution/broker.md)を参照する。以下の「実装で分かったこと」(bufferingとdeadlock、環境変数とcwdの指定、timeout)は、今も有効である。

# build toolとworkerの接続(最初の縦の一本)

対応するspec: [local execution](../../spec/execution/local-execution.md)、[broker protocol](../../spec/distribution/broker-protocol.md)。実装: `src/60_worker.u`。仮置きであり、確定ではない。

## 一時的な逸脱

最初の縦の一本では、**brokerを入れず**、build toolが、workerを子processとして起動し、標準入出力(pipe)で、直接つなぐ。workerが1つだけなので、routingも、leaseも、要らない。specは、localでもbrokerを使うとしているため、これは**一時的な逸脱**である。brokerは、次の段階で足す。

逸脱を小さくするため、次の点は、specどおりにしている。

- build toolとworkerは、別processである。workerの実行形式(`cantor-worker`)は、`ucm bundle`で作る。
- 送るのは、Action objectの**参照**(CAS上のdigest)だけである。workerが、CASから、Action objectと、入力を取得する。出力も、CASへ保存し、ActionResultの参照(digest)を返す。
- workerは、build toolのmemoryを参照しない。

## 通信

- **framing**: 8 byteのbig-endianの長さ + 本体。
- **request**: 種類の印(`cantor-run-v1`)と、Action objectのdigest。
- **response**: `ok` + ActionResult、または、`error` + メッセージ。
- workerは、request-responseを順に処理し、stdinが閉じられたら終了する。起動の引数は、storeのroot。

## 実装で分かったこと

- **buffering**: 標準出力と、子processのstdinは、既定では、bufferされる。`Handle.setBuffering ... NoBuffering`を設定しないと、相手が、応答を待ち続ける。
- **deadlock**: 大きなframeを、すべて書いてから読むと、pipeのbufferが埋まり、両方が止まる。書き込みと読み取りを、別の線で行う必要がある(testで確認)。現在のprotocolは、小さいframeだけなので、問題にならない。
- **子processへの環境変数とcwd**: `IO.Process.start`は、指定できない。`/usr/bin/env -i K=V ... /bin/sh -c 'cd "$1"; shift; exec "$@"' sh <dir> <argv>`で指定する。`argv[0]`は、絶対pathにする(`PATH`を設定しないため)。
- **timeout**: 別の線が、50msごとに終了を確認し、時間を超えたら`kill`する。exit statusは、124とする。

## 未実装

- sandbox(入力の読み取り専用、network遮断、host fileの遮断)。
- 一時領域の位置(`<store root>/sandbox/`)と、後始末(`rm -rf`をprocessとして起動)。
