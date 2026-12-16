# compile cache

## 目的と scope

この spec は、BUILD 相当の module と rule library の compile 結果を、独立した module 単位で再利用するための要件を定める。target discovery、target instantiation、Action Cache、worker の definition cache とは別の cache とする。

## モデル

compile cache の entry は、要求 target の定義の closure の[code bundle](../build-sources/ucm.md#rule-codeの読み込みcode-bundle)である。key は、定義の closure の hash と、cantor-build の版(UCM の版を含む)から作る。source module、rule library の interface、Unison definition hash 等が、closure の hash に反映される。Unison の content-addressed code を利用すると、名前ではなく definition hash に基づいて同一性を扱えるため、compile cache と 型定義の配布を簡潔にできる可能性がある。

要求 target の定義の closure 単位の compile cache と query 起点の評価を組み合わせ、変更・cache の状態に応じて再処理する。repository 全体を単一 executable に compile / link することを実行の前提にはしない。

## 要件・制約

無関係な module や subtree の変更を、その module の compile cache invalidation の理由にしない。repo 全体設定への全変更が全 package の無条件な再 compile を必要とする構造も、通常の build の必須経路にしない。

Unison definition hash による同一性と、言語 rule の Provider 型の互換性は同じ問題ではない。別 library が同名・同形に見える Provider 型を持っていても、それが自動的に型互換になるとは限らない。独立 module 間で `Target<P>` と Provider を受け渡す場合、hash による cache hit だけを根拠に互換性を仮定しない。

小さな build CLI と長寿命の evaluator / compiler を分離してもよい。ただし、短命 CLI と長寿命 daemon のどちらが適するかは設計上の確定事項ではなく、Unison の interpreter / JIT 性能を含めて実 workload で比較する。

## 未決事項

独立した rule module 間の `Target<P>` と Provider の型互換性、必要な変換、error 表示は実験で確認する。あわせて、source 更新から parse / typecheck までの時間、無関係定義変更時の再処理量、新規 process / daemon、interpreter / JIT の差を測定する。現時点では、長寿命 daemon や JIT が十分な性能を出すことを要求として確定しない。
