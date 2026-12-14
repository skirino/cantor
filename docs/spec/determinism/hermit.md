# Hermit による selective execution

## 目的と scope

この spec は、Hermit の制約により Linux x86_64 に限って、選択した `Deterministic` / `Chaos` Action に Hermit を適用する際の制御対象、Action key、適用限界を定める。全 Action への一律適用や、build system の必須 backend としての採用は含まない。

## モデル

Hermit は execution worker / container の内部で、時刻、乱数、thread schedule 等を制御する。一方、filesystem、外部入力、実行権限、外部 network は worker / container 側の制御対象として分ける。

Hermit は security boundary ではなく、host file の変更や外部 network を自動的に排除するものでもない。このため Hermit だけを sandbox とせず、toolchain や外部入力を明示する通常の実行規約を維持する。

## Action key

Hermit の binary / resources / version、epoch、RNG seed、scheduler seed、backend、各種設定も Action key に含める。同じ `Normal` Action と、`Deterministic` / `Chaos` policy 下の Action を、実行条件の差を隠したまま同一視しない。

`Chaos` の探索では `test + seed` を独立 Action にすることで、各 schedule を再現可能な単位として cache・並列実行できる。ただし、固定 seed / schedule で成功することは、他の schedule における race の不存在を証明しない。

## 適用限界

対応範囲と performance は未検証であり、実 workload で確認する。初期の適用先は codegen、flaky test、reproducibility 確認、故障実行の debug 等に限定する。Action 内の大規模並列 build を一つの deterministic Action にするより、独立した Action を外側の engine で並列実行する構成を優先する。

deterministic 実行の再現性と、race が存在しないことの証明は区別する。また、通常の Linux build / test を任意に包める汎用 sandbox としての適合性を前提しない。

## PoC の測定・検証観点

Hermit 実験では、少なくとも次を確認する。

- 同一 worker で stdout、stderr、exit status、artifact digest を比較する。
- 異なる worker / kernel / CPU で比較する。
- 非対応 syscall や実行形態が fail closed になるか確認する。
- 実行 overhead を測る。
- chaos seed で発見した問題を再現できることを確認する。

これらは導入済み機能の保証ではなく、対応範囲と採用条件を判断するための実験項目である。
