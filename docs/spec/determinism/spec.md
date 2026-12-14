# deterministic / chaos 実行

## 目的と scope

この領域は、選択的なdeterministic / chaos実行と、その結果の解釈を定義する。

## 共通原則

deterministic executor は build system 全体の成立条件や必須 backend にはしない。実行worker / containerによるhermeticityと、Hermitによる時刻・乱数・thread schedule等の制御は別の責務であり、deterministic実行を単独のsecurity sandboxとして扱わない。

## 子 spec

- [ExecutionPolicyとtestの区別](execution-policy.md): Normal / Deterministic / Chaos、native testとの違い、非標準executorの位置付け。
- [Hermitによるselective execution](hermit.md): Linux x86_64での制御範囲、Action key、limitationと検証項目。
