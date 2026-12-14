# distribution: opaque payloadとreference protocol

## 目的とscope

Unison製build toolとexecution workerの間へ、言語非依存のbrokerを挟んでvalueを配布するmodelを定義する。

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
broker（実装は任意） ──→ execution worker（Unison）
  job / lease / routing        依存補填 / deserialize / process実行
```

build tool / engineとexecution workerはUnisonで実装する。brokerの実装言語や実行基盤は要件ではなく、payloadに依存しなければ何で実装してもよい。serialized Unison payloadはbrokerにとってopaqueであり、`Target<P>`、Provider、Build DSL、言語metadataを解釈しない。Action object、Artifact、stdout / stderr等の実体はobject storageに置き、巨大payloadをbroker messageへbase64等でinline埋め込みしない。

Action objectは関数やcodeを含まないデータであり、workerは自身のcodeでそれを解釈・実行する。workerへ配布・補填するのはdeserializeに必要なデータ型の定義だけで、言語ruleやtermは配布しない。言語ruleの評価はbuild tool側で行う。型定義のpublishと補填は[definition loading](definition-loading.md)で定義する。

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
- [definition loading](definition-loading.md): Action objectのデータ型定義のpublish、fresh workerでの再帰補填。
- [runtime compatibility](runtime-compatibility.md): `.uc` / unisonrt / bundle、runtime / codec、Provider型と性能検証。

個々の制御field、reference、型定義の補填、runtimeの未検証前提は子specを正本とする。workerと外部processの信頼境界は[hermeticity](../hermeticity/spec.md)、実体の保存は[storage](../storage/spec.md)に委ねる。
