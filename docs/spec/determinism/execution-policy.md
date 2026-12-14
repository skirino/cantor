# ExecutionPolicyとtestの区別

## 目的と scope

この spec は、必要な Action / test にだけ deterministic / chaos 実行を選択するための実行 policy と、native testとの違いを定める。deterministic executorをbuild system全体の成立条件や必須backendにはしない。

## ExecutionPolicy

Linux x86_64 では、Hermit を選択的な実行 policy として実験する。

```text
ExecutionPolicy
  = Normal
  | Deterministic HermitConfig
  | Chaos HermitConfig Seed
```

全 Action に deterministic executor を一律適用しない。初期は codegen、flaky test、reproducibility 確認、故障実行の debug 等へ限定し、対応範囲と performance を実 workload で検証する。

Action 内の大規模並列 build を一つの deterministic Action にするより、独立した Action を外側の engine で並列実行する構成を優先する。Hermitに適用する詳細な設定とAction keyは[Hermitによるselective execution](hermit.md)を正本とする。

## testの区別

| test 実行 | 確認する対象 |
| --- | --- |
| native | 実際の並列性・performance |
| deterministic | 固定 seed / schedule による再現性 |
| chaos | 複数の再現可能な schedule の探索 |

`test + seed` を独立 Action にすれば、chaos 探索も cache・並列実行できる。固定 schedule で毎回成功することは race がないことの証明ではないため、deterministic test と探索用 test を混同しない。

## 非標準executorの位置付け

DeCl は deterministic な machine code と専用 runtime API の基盤であり、通常の Linux build / test をそのまま包む代替 executor ではない。rr は record 後の replay には有用だが、初回実行の determinism を保証しない。DetTrace、Antithesis を含め、これらは標準 Action executor とせず、将来の研究・debug 統合の参考とする。
