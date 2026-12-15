# execution: engine と Action 実行

## 目的と scope

queryから確定したgraph IRのActionを、local / remoteで共通の意味論とprocess境界を使って実行する構成を定義する。

## 全体構成

build tool / engine、broker、execution workerは別processとする。build toolとexecution workerはUnisonで実装する。brokerはpayloadの型や言語に依存せず、実装言語や実行基盤は要件としない。Action objectやArtifactの実体はobject storageに置き、brokerへ渡すのは実体への参照と制御情報である。

```text
query起点のbuild definition / target discovery
  ↓ lazy load / 必要な評価
Target / Provider / Artifact / 必要範囲のgraph IR(動的拡張で追加される)
  ↓
build tool process: Unison製engine / scheduler
  ↓ Action object referenceを含む依頼
broker process（実装は任意、payloadはopaque）
  job状態 / lease / cancellation / routing
  ↓
execution worker process（Unison製）
  不足した型定義をobject storageから補填
  deserialize
  ↓
command / compiler / test等の実行process
  ↓
ActionResult参照 / CAS artifacts / serialized object参照

build tool process ─────↔ object storage
execution worker process ─↔ object storage
  cas/ / unison-objects/ / action-cache/
```

brokerはpayloadをdeserializeしない。巨大な値をbase64等でbroker messageへ埋め込んで中継する構成は取らない。localでもbuild tool、broker、workerを別processとし、各processから同じstorage adapter / protocol経路でobject storeを使う。

## engineの責務

言語非依存のengine coreは次を担当する。

- queryに必要な依存closureのlazyな評価、discovery、graph IRの確定
- Action出力を入力にする[動的graph拡張](../planning/dynamic-graph.md)の評価(Build abilityの範囲で行う)
- label、DAG、dependency解決と、cycle・未定義参照・出力衝突等の検査
- 言語依存rule / adapterが作った共通表現からAction IRを生成する
- 確定したgraph上で、依存outputの準備できたActionをexecutorへ渡す
- Action Cacheの照会、Action Resultと出力Artifactの回収、要求されたtargetの[既定の出力の取り出しと結果の報告](build-results.md)
- broker / object storageのadapterを通じたlocal / remote実行

反対に、`Target<P>`の`P`、言語固有attributes、compilerやpackage managerの意味はengine coreで解釈しない。言語依存処理を別processにするかどうかとは別に、core / ruleの責務境界は維持する。

## local / remote共通原則

- Actionの宣言、参照方式、serialization、実行政策を実行先で変えない。
- build tool、broker、workerを別processとし、localをin-process function callに省略しない。
- workerはbuild toolのmemoryやUCM codebaseへの暗黙のaccessを前提にしない。
- 実体への参照をprotocolで受け渡し、payloadの実体はobject storageから取得する。
- local / remoteの切替は、brokerとobject storeのendpoint / adapter差替を基本とする。
- remote executionや型付きtransportだけによってhermeticになるとは扱わない。

## 子spec

- [Action semantics](action-semantics.md): ActionSpec / ActionResultと、REAPIを必須としない場合にも必要な実行上の意味論。
- [対応platform](platform.md): 初期にtargetとするplatformと、platformごとの制約。
- [利用者向けのコマンド](commands.md): 初期のコマンド(`build` / `test` / `query`)と範囲外。
- [buildの成果物と結果の報告](build-results.md): 既定の出力、localへの取り出し、build / testの結果と終了状態。
- [local execution](local-execution.md): localでも使用する別process群と、local disk storeの最適化範囲。
- [scheduling](scheduling.md): graph確定前後のAction開始、将来のpipeline化、未決の異常系。
- [distribution](../distribution/spec.md): opaque payload、broker protocol、定義補填、runtime互換性。
- [storage](../storage/spec.md): CAS、Unison object、Action Cacheの保存責務。
- [hermeticity](../hermeticity/spec.md): 実行環境を再現可能にするための規約と未検証の信頼境界。
