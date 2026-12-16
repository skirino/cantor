# 用語集

各用語に、一文の説明と、正本のspecへのリンクだけを置く。定義そのものは、ここでは二重に持たない。

## model

| 用語 | 説明 | 正本 |
| --- | --- | --- |
| Target | 依存解決の単位。 | [target](model/target.md) |
| TargetSpec | engine coreが扱うtargetの共通表現。 | [target](model/target.md) |
| `Target<P>` | Unison製ruleが扱う、型付きの公開情報`P`を持つtarget。 | [target](model/target.md) |
| Provider | targetが依存する側へ公開する情報。`Target<P>`の`P`。 | [provider-and-action](model/provider-and-action.md) |
| 標準の公開情報 | engine coreが解釈する公開情報(既定の出力、test情報)。 | [target](model/target.md#標準の公開情報) |
| Artifact / ArtifactTree | Actionの入出力となるfile / directoryへの参照。 | [artifacts](artifacts/spec.md) |
| Action | commandなどを`ActionSpec`で記述する処理の単位。 | [action-semantics](execution/action-semantics.md) |
| configuration | buildの対象platformと、利用者が渡す設定値。 | [platform](execution/platform.md) |
| label | targetを指定する名前。 | [query-resolution](planning/query-resolution.md) |

## planning

| 用語 | 説明 | 正本 |
| --- | --- | --- |
| target instantiation | target定義からTargetSpec / Providerを計算するplan側の処理。 | [instantiation-cache](caching/instantiation-cache.md) |
| discovery | source / configだけから、Actionの実行前にtargetを得る処理。 | [target-discovery](planning/target-discovery.md) |
| 動的graph拡張 | Actionが生成したArtifactの内容から、targetなどを追加する処理。 | [dynamic-graph](planning/dynamic-graph.md) |
| graph freezing | Actionの開始に必要なgraphを確定すること。 | [graph-freezing](planning/graph-freezing.md) |
| `Build` ability | plan構築で許される操作を限定するUnisonのability。 | [typed-unison-rules](language-rules/typed-unison-rules.md) |
| code bundle | UCM が compile した、target の定義の closure の code。build tool が読み込んで評価する。 | [ucm](build-sources/ucm.md#rule-codeの読み込みcode-bundle) |
| 読み取り集合 | discovery / instantiationが読んだfile、directory、存在確認の記録。 | [target-discovery](planning/target-discovery.md) |
| source snapshot | 一つのbuildが観測するsource / configの一貫した内容。 | [source-artifacts](artifacts/source-artifacts.md) |

## execution

| 用語 | 説明 | 正本 |
| --- | --- | --- |
| ActionSpec | planの時点のActionの宣言。入力のdigestは持たない。 | [action-semantics](execution/action-semantics.md) |
| Action key | 入力をdigestに解決したActionSpecのdigest。Action Cacheのkey。 | [action-cache-identity](caching/action-cache-identity.md) |
| Action object | workerへ渡す、解決後のActionSpecを表すデータ。codeを含まない。 | [action-semantics](execution/action-semantics.md) |
| ActionResult | Actionの結果(exit status、出力digestなど)。 | [action-semantics](execution/action-semantics.md) |
| 基盤の環境 | workerが提供する最小限の環境(libcなど)。識別子がkeyに入る。 | [platform](execution/platform.md#基盤の環境) |
| ExecutionPolicy | Normal / Deterministic / Chaosの実行方式。 | [execution-policy](determinism/execution-policy.md) |

## storage / distribution

| 用語 | 説明 | 正本 |
| --- | --- | --- |
| CAS | 内容digestで参照する不変のobject store。 | [cas](storage/cas.md) |
| Action Cache | Action keyからActionResultへの対応。 | [action-cache-identity](caching/action-cache-identity.md) |
| broker | job、lease、routingを扱うprocess。payloadはopaque。 | [broker-protocol](distribution/broker-protocol.md) |
| 定義補填 | deserializeに必要なデータ型の定義を、object storageから取得すること。 | [definition-loading](distribution/definition-loading.md) |
