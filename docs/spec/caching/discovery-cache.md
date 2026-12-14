# discovery cache

## 目的と scope

この spec は、graph 確定前に行う target discovery の結果を再利用するための cache 入力と、通常 Action との境界を定める。cache object の保存方式そのものは扱わない。

## モデル

discovery cache は、入力 source / config snapshot、tool digest、argument、対象環境、protocol version 等から作る。外部 discovery tool の実行結果として、target 群と依存を取得し、graph 確定前の configuration / discovery 処理として利用する。

同じ対象が複数の dependency から参照された場合に、package discovery を target ID / discovery key 等で memoize することも、この処理の重複を避ける境界の一部である。

## 要件・制約

discovery tool は外部 process として実行しても、通常の build Action とは分離する。discovery は source、lockfile、明示設定など、build Action の出力以外から決定できる入力だけに依存し、どの discovery を実行するかは query と package 規則から決定できなければならない。

初期実装では、discoveryで生成したtargetも含め、必要な依存closureを通常Action開始前に確定する。label重複、未定義dependency、cycle、attribute検証を実行前に行える範囲でdiscoveryを構成し、確定後のimport解析やAction出力を確定済みgraphへ戻さない。将来の部分graph単位の実行を含む確定条件は[graph freezing](../planning/graph-freezing.md)に従う。

通常 Action Cache と discovery cache の key と invalidation を共有しない。Action の command / input root 等を基準とする cache と、source / config snapshot と discovery tool の identity を基準とする cache は、異なる purpose を持つ。

cache object の配置、参照関係、GC、retention policy はこの spec の scope 外とし、storage 側の設計に委ねる。

## 未決事項

dynamic target discovery の反復範囲と、import 解析をどこまで認めるかは未決である。ただし、graph 確定前に必要 closure が有限に確定し、build Action 出力に依存しないことは維持する。cache key の具体的な snapshot 表現も、source layout とあわせて確定する必要がある。
