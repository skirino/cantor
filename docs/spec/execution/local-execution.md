# local execution: remote と同じ別 process 経路

## 目的と scope

local-onlyでもremote executionと同じserialization、object reference、broker protocolを検証できるように、build tool、local broker、local execution workerを別processで動かす構成を定義する。各processはlocal disk上のobject storeを共有できる。

## モデル

```text
build tool process
  ↕ broker protocol / object reference
local broker process
  ↕ broker protocol / object reference
local execution worker process

build tool / local worker
  ↕ 必要な実体の取得・保存
local disk object store（共有disk）
```

local broker は opaque payload の中身を解釈しない。Action object、Artifact、ActionResult 等の大きな実体は local disk object store に置き、protocol では reference を受け渡す。in-process function call や、build tool と worker の間だけの特別な値受け渡しでこの経路を省略しない。

local broker / worker が同じ host にあっても、remote と同じ境界で次を検証できるようにする。

- 型定義の不足と object storage からの補填
- deserialize とその失敗
- worker crash
- retry、cancellation、cache 判定

これらは検証する現象の列挙であり、異常時の詳細な処理規約は [scheduling](scheduling.md) の未決事項とする。

## 要件・制約

- build tool、local broker、local workerの三つを別processで起動し、local workerだけをbuild tool内に組み込まない。local disk object storeは別processを必須とせず、各processがstorage adapter経由で共有する。
- local worker が build tool の memory、process 内 cache、UCM project / codebase へ暗黙に access してはいけない。
- worker へ必要な value は、remote と同じく serialize、object reference、型定義の補填によって渡す。
- local store と broker は endpoint / adapter 差替の対象であり、ActionSpec や Action の意味論を local 用に変えない。
- fresh worker を UCM や codebase なしで起動し、build tool 側で新しく定義したデータ型を補填して deserialize できるかを確認する。

## 起動・終了と同時のbuild

- 利用者が、local broker / local workerを個別に起動する必要はない。`build` / `test`の実行で、必要なprocessはbuild toolが自動で起動する。
- local broker / workerは、build間で再利用してよい。build ごとに起動して終了する形でも、常駐させる形でもよい。どちらにするかは、設計と測定で決める([lazy evaluation](../planning/lazy-evaluation.md)の未決事項)。
- 同じmachineで同時に走る複数のbuildは、同じlocal disk object storeを共有できる。互いの結果を壊さないことは、CASの不変性([CAS](../storage/cas.md))と、Action Cacheの先勝ち([entryの意味](../caching/action-cache-identity.md))で保証する。
- 同時のbuildが読むsource / configの一貫性は、buildごとに保たれる([source snapshot](../artifacts/source-artifacts.md))。他のbuildの編集や実行は、その保証を変えない。

## 共有 disk による最適化

同じ host 上の object store や worker 間で、共有 disk による copy 削減を選択してよい。これは実体配置と data path の最適化であり、次を意味しない。

- worker から build tool の memory への直接参照
- UCM codebase への暗黙の依存
- reference protocol の省略
- 入力宣言や content digest 検証の省略
- [入力の保護](action-semantics.md#入力の保護と書き込み可能な場所)(Actionが入力を書き換えても、共有 disk 上の object に影響しないこと)の省略

共有 disk によって copy を減らす場合でも、remote で必要な object の所在と整合性を別の特別ルールで曖昧にしない。

## object store の選択

最初は local disk object store でよい。RustFS 等の S3-compatible store も選択肢として接続できる構成を維持するが、RustFS を必須 component にはしない。

RustFS等のserver型storeを選ぶ構成では、そのserver processを追加する。いずれの場合も、実際に利用するS3 APIとconditional write等のbackend capabilityをcontract testで確認する。これは互換性の検証項目であり、採用済みの結論ではない。

## 未検証前提・未決事項

- 別 process の local 経路でも、十分な起動時間・throughput・cache locality が得られるかを測る。
- remote と同じ方法で definition 補填と deserialize が成立するかを PoC で確認する。
- 共有 disk 最適化の具体的な data path は実装と測定で決める。
- crash / retry / cancellation の結果整合性、lease 等の詳細はここで定めない。

関連: [execution 全体](spec.md)、[definition loading](../distribution/definition-loading.md)、[CAS](../storage/cas.md)。
