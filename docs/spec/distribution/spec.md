# distribution: opaque payloadとreference protocol

## 目的とscope

Unison製build toolとexecution workerの間へ、言語非依存のbrokerを挟んでcode / valueを配布するmodelを定義する。

## モデル

```text
build tool（Unison）
  ActionSpec / serialized Unison value / 依存定義
    │ 実体をpublish
    ▼
object storage
  unison-objects/、cas/、action-cache/
    ▲                         │
    │ referenceを解釈せず中継   │ 実体を取得・保存
    │                         ▼
broker（TypeScript等） ──→ execution worker（Unison）
  job / lease / routing        依存補填 / deserialize / process実行
```

build tool / engineとexecution workerはUnisonで実装し、brokerはTypeScript等で実装できる。serialized Unison payloadはbrokerにとってopaqueであり、`Target<P>`、Provider、Build DSL、言語metadataを解釈しない。Action object、Artifact、stdout / stderr等の実体はobject storageに置き、巨大payloadをbroker messageへbase64等でinline埋め込みしない。

workerには、共通protocol、storage client、deserialize、依存補填等のbootstrap定義と、build tool側から配布する言語rule / target type / Action type等の動的定義を区別する。全ruleと全target typeをworkerへ事前bundleしない。それぞれのpublish、補填、実行可能性は子specで定義する。

## 共通原則

- local / remoteで同一のreference-based protocolとserializationを使う。
- workerはbuild toolのmemory、UCM project / codebaseへ暗黙にaccessしない。
- root serialized objectだけでexecution環境が自動的にできるとは仮定しない。
- runtime / codecの互換性と、長期保存するAction identityを区別する。
- protocol versioning、認証・権限、runtime compatibilityはpayload schema evolutionとは別に管理する。
- REAPI互換を必須としないが、必要な[Action semantics](../execution/action-semantics.md)を省略する理由にはしない。

## 小 spec

- [broker protocol](broker-protocol.md): BrokerEnvelopeと制御情報の責務、未設計のwire format。
- [object references](object-references.md): digest / size / codec / runtime compatibilityとinline転送の制約。
- [definition loading](definition-loading.md): root値と依存closureのpublish、fresh workerでの再帰補填。
- [runtime compatibility](runtime-compatibility.md): `.uc` / unisonrt / bundle、runtime / codec、Provider型と性能検証。

個々の制御field、reference、動的code配布、runtimeの未検証前提は子specを正本とする。workerと外部processの信頼境界は[hermeticity](../hermeticity/spec.md)、実体の保存は[storage](../storage/spec.md)に委ねる。
