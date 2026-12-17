# discovery cache

## 目的と scope

この spec は、graph 確定前に行う target discovery の結果を再利用するための cache 入力と、通常 Action との境界を定める。cache object の保存方式そのものは扱わない。

## モデル

discovery cache は、tool digest、argument、対象環境、protocol version 等から作る。source / config は、repository 全体の snapshot ではなく、[discovery の読み取り集合](../planning/target-discovery.md)で扱う。外部 discovery tool の実行結果として、target 群と依存を取得し、graph 確定前の configuration / discovery 処理として利用する。

同じ対象が複数の dependency から参照された場合に、package discovery を target ID / discovery key 等で memoize することも、この処理の重複を避ける境界の一部である。

## 再利用の判定

cache entry は、discovery の結果と、そのときの読み取り集合を持つ。

- 同じ tool digest、argument、対象環境、protocol version の entry を探し、読み取り集合を現在の snapshot と照合する。読んだ file の内容 digest、列挙した directory の結果、存在しなかった path のすべてが一致する場合に限り、結果を再利用する。一つでも異なれば、discovery を再実行する。
- 読み取り集合に含まれない file の変更は、再利用を妨げない。無関係な file や package の変更で、discovery cache は無効にならない。
- 再実行した結果は、新しい読み取り集合とともに保存する。
- 読み取り集合の照合は、要求 target の discovery に必要な file だけを対象にし、repository 全域の走査を必要としない。

## 要件・制約

discovery tool は外部 process として実行しても、通常の build Action とは分離する。ただし[入力隔離の規約](../hermeticity/input-isolation.md)は通常の build Action と同様に適用し、tool は pin する。discovery は source、lockfile、明示設定など、build Action の出力以外から決定できる入力だけに依存し(Action 出力を使う拡張は discovery ではなく動的 graph 拡張である)、どの discovery を実行するかは query と package 規則から決定できなければならない。

discoveryで生成したtargetも含め、そのdiscoveryに依存するActionの開始前に、追加分を確定・検証する。label重複、未定義dependency、cycle、attribute検証を、確定前に行える範囲でdiscoveryを構成する。確定後のimport解析を確定済みgraphへ戻さない。Action出力を入力にする拡張は[動的graph拡張](../planning/dynamic-graph.md)として別に扱い、そのcacheは[instantiation cache](instantiation-cache.md)で扱う。確定条件は[graph freezing](../planning/graph-freezing.md)に従う。

通常 Action Cache と discovery cache の key と invalidation を共有しない。Action の command / input root 等を基準とする cache と、source / config snapshot と discovery tool の identity を基準とする cache は、異なる purpose を持つ。

cache object の保存先は[`plan-cache/`](../storage/logical-stores.md)である。配置、GC、retention policy はこの spec の scope 外とする([retention and GC](../storage/retention-and-gc.md))。

## 未決事項

dynamic target discovery の反復範囲と、import 解析をどこまで認めるかは未決である。ただし、discovery 自体が有限に終了し、build Action 出力に依存しないことは維持する。読み取り集合の具体的な表現と、照合の実現方法は、source layout とあわせて確定する必要がある。
