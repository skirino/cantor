# compile cache と JIT の検討メモ

対応する spec: [compile cache](../../spec/caching/compile-cache.md)

調査時点の Unison 2.0.2 では、LLVM JIT は experimental・default off であり、通常 mode では 100 回呼出後に compile する。disk cache もないため、短命 query では恩恵が小さい可能性がある。典型的な code について interpreter 比 5〜10 倍という説明は、build workload での実測値ではない。

affine ability handler は JIT 対象だが、非 affine continuation、`IO`、`Code` / `Value` 等では interpreter へ戻る。このため Build / graph handler は単純な設計を先に試し、JIT の効果を前提とせず測定する。

