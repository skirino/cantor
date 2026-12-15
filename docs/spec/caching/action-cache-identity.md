# Action Cache の identity

## 目的と scope

この spec は、長期保存する Action Cache の key に使う `ActionSpec` の安定した表現と、Unison object transport / definition cache との分離を定める。cache object の保存場所や GC は扱わない。

## モデル

Action Cacheと外部実行のための[`ActionSpec`の構成](../execution/action-semantics.md)を正本とする。

keyはcommand、入力(内容digestに解決したもの)、toolchain、platform、network access policy、execution policy、Action protocol version等から作る。入力の内容digestは上流Actionの完了後に確定するため、keyは入力のすべてが確定した後に計算する。graph確定時には計算しない。長期保存には、Unisonの高級な値transportに使うopaque objectではなく、安定した`ActionSpec`のcanonical digestを使う。

## cacheする結果

Action Cacheには、成功したActionの結果だけを保存する。失敗したAction(exit statusが0以外、timeout、worker側の失敗など)の結果は保存しない。失敗したActionは、次のbuildで再び実行される。

- test targetも同じ規則に従う。成功したtestの結果はcacheされ、失敗したtestは毎回再実行される。
- 「cacheしない」「常に再実行する」といった、Actionごとのcache policyは現時点では持たない。必要になった時点で、Action keyへの反映も含めて追加する。
- flaky testで一度成功した結果は、同じAction keyである限りcacheから返される。flakyの検出や再試行は、この仕様の範囲外とする。

## 要件・制約

Action の意味を表す canonical 表現と、serialized Unison object の byte 列を区別する。worker への 型定義の配布 cache、worker local の definition cache、runtime / codec の互換性情報を Action Cache key と混同しない。Unison の serialize format や runtime が変化したとき、無関係な Action Cache invalidation が起こらないようにするためである。

逆に、command、入力、toolchain、platform、execution policy 等の Action の意味に関わる差を、transport 上の同一性によって見逃してはならない。Unison definition hash は有用だが、broker protocol、runtime / codec 互換性などの運用上の version 管理を全て代替するものではない。

runtime / codec の適合判定と、Action key の安定性は別の責務として扱う。object reference や broker envelope の schema evolution のために、長期保存用 Action key を不必要に変更しない。

## 未決事項

Action key の具体的な canonical 表現、`ActionSpec` の versioning、runtime 変更時の互換性は未決である。どの field の変更が Action key を変え、どの互換性情報を実行可否の判定だけに使うかは、実際の runtime / codec 更新を伴う実験で確認する必要がある。
