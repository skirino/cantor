# compile cache

## 目的と scope

この spec は、BUILD 相当の module と rule library の compile 結果を、独立した module 単位で再利用するための要件を定める。target discovery、target 評価、Action Cache、worker の definition cache とは別の cache とする。

## モデル

compile cache は、source module、rule library の interface、Unison definition hash 等から作る。Unison の content-addressed code を利用すると、名前ではなく definition hash に基づいて同一性を扱えるため、compile cache と code 配布を簡潔にできる可能性がある。

package / module 単位の independent compile cache と query 起点の評価を組み合わせ、変更・cache の状態と要求 target の依存 closure に応じて再処理する。repository 全体を単一 executable に compile / link することを実行の前提にはしない。

## 要件・制約

無関係な module や subtree の変更を、その module の compile cache invalidation の理由にしない。repo 全体設定への全変更が全 package の無条件な再 compile を必要とする構造も、通常の build の必須経路にしない。

Unison definition hash による同一性と、言語 rule の Provider 型の互換性は同じ問題ではない。別 library が同名・同形に見える Provider 型を持っていても、それが自動的に型互換になるとは限らない。独立 module 間で `Target<P>` と Provider を受け渡す場合、hash による cache hit だけを根拠に互換性を仮定しない。

小さな build CLI と長寿命の evaluator / compiler を分離してもよい。ただし、短命 CLI と長寿命 daemon のどちらが適するかは設計上の確定事項ではなく、Unison の interpreter / JIT 性能を含めて実 workload で比較する。

## JIT に関する未検証の注記

調査時点の Unison 2.0.2 では、LLVM JIT は experimental・default off であり、通常 mode では 100 回呼出後に compile する。disk cache もないため、短命 query では恩恵が小さい可能性がある。典型的な code について interpreter 比 5〜10 倍という説明は、build workload での実測値ではない。

affine ability handler は JIT 対象だが、非 affine continuation、`IO`、`Code` / `Value` 等では interpreter へ戻る。このため Build / graph handler は単純な設計を先に試し、JIT の効果を前提とせず測定する。

## 未決事項

独立した rule module 間の `Target<P>` と Provider の型互換性、必要な変換、error 表示は実験で確認する。あわせて、source 更新から parse / typecheck までの時間、無関係定義変更時の再処理量、新規 process / daemon、interpreter / JIT の差を測定する。現時点では、長寿命 daemon や JIT が十分な性能を出すことを要求として確定しない。
