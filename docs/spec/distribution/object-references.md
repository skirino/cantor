# object references: 実体の所在と transport identity

## 目的と scope

opaque な Unison object、Action object、Artifact、ActionResult 等の実体を object storage に置き、broker protocol ではその参照を受け渡すための要件を定義する。社内 transport のための object identity と、長期保存する stable Action identity を混同しない。

## モデル

object reference は、少なくとも参照先の特定と検証、decode の可否判断に必要な情報を持つ。

```text
ObjectReference
  digest
  size
  codec
  runtime compatibility情報（必要なもの）
```

broker が解釈するのはこの参照と制御情報であり、参照先の serialized payload ではない。実体の取得と必要な digest 検証は build tool / worker、storage adapter 側で行う。

```text
Action object / serialized value / Artifact bytes
  ↓ object storageへ保存
object reference
  ↓ brokerを通して受け渡し
workerが実体を取得
  ↓ codec / runtime compatibilityを確認
依存定義を補い、deserialize / 実行
```

## 要件・制約

- digest は内容を特定・検証するために使い、size は実体の大きさを扱うために保持する。
- codec には serialized bytes を decode するために必要な識別情報を持たせる。未設計の具体 schema は確定しない。
- Unison code / value では、必要に応じて runtime / serialize format の compatibility 情報を参照に関連付ける。
- 巨大 payload を base64 等で JSON / broker message へ埋め込まない。object storage からの直接 download、stream、bulk 処理を使う。
- reference を受け渡すことは、参照先や依存 closure が既に存在することの証明ではない。publish と補填は別の責務として実装する。
- CAS の content digest と ETag を同一視しない。CAS 固有の検証は [CAS](../storage/cas.md) を正本とする。

## transport identity と Action identity の分離

object reference と definition hash は、今回の code / value transport や definition cache に有用である。一方、stable Action identity は、実行内容を長期的に比較・cache するための別の規約である。

Unison の serialize format、codec、runtime、配布方法が変わっても、それだけで無関係な Action Cache invalidation が起こらないようにする。反対に、同じ stable ActionSpec だからといって、異なる codec / runtime の serialized bytes が常に decode できることにもならない。

```text
社内 opaque transport
  object reference / definition hash / codec / runtime compatibility

Action Cache
  安定したcanonical ActionSpecに基づくAction identity
```

Action Cache key の定義は [Action Cache identity](../caching/action-cache-identity.md) を正本とし、ここでは新しい key 構成を定めない。

## 未検証前提・未決事項

- digest、size、codec、runtime compatibility を表す具体的な reference schema。
- serialized bytes と definition hash、依存 closure を storage 上でどう対応付けるか。
- runtime 間で利用可能な codec と、互換性を判定する実装。
- 多数の小 file に対する object 操作回数は実測し、bulk 化の対象と効果を決める。

関連: [broker protocol](broker-protocol.md)、[runtime compatibility](runtime-compatibility.md)、[definition loading](definition-loading.md)。
