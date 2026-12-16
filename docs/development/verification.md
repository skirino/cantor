# 検証計画

この文書は、設計上の重要な仮定をどの順序で検証し、何を記録するかをまとめる非規範的な資料である。個々の要件は[spec](../spec/model/spec.md)、実装の順序は[開発計画](plan.md)を正本とする。

「設計に記載されている」「実装された」「実workloadで有効と確認された」は区別する。特に、Unisonの公式modelに近い構成を採ること自体は、必要なruntime操作や性能が実現できることの証拠にはしない。

## 優先する実証

### 1. query起点の評価とgraphの境界

対象:

- [lazy evaluation](../spec/planning/lazy-evaluation.md)
- [target discovery](../spec/planning/target-discovery.md)
- [graph freezing](../spec/planning/graph-freezing.md)
- [動的graph拡張](../spec/planning/dynamic-graph.md)

無関係なsubtreeやtargetを追加し、single target buildでそれらをload / evaluateしないことを確認する。共有dependencyの評価回数、source / config変更時の再評価範囲、discoveryと通常Actionの開始順を記録する。

Actionが新しいtargetやProviderを動的graph拡張を経ずに返そうとする場合は、graphを変更せず規約違反として扱えることを確認する。拡張を経る場合は、追加のみ・検証・有限性の不変条件が守られることを確認する。sourceや明示設定からのdiscoveryは別に確認する。

### 2. 二つのrule実装方式

対象:

- [Unison製typed rule](../spec/language-rules/typed-unison-rules.md)
- [外部rule process](../spec/language-rules/external-rule-process.md)

同じtargetを両方式で定義し、core側のgraph / Action IRと実行結果を比較する。言語固有の属性検証がadapterに留まっていること、Unison製ruleでgenerator Actionへ言語別Providerを付けられることを確認する。

別々のrule libraryが同名・同形に見えるProvider型を使う場合も試し、hashの違い、変換の必要性、error表示を記録する。型名だけで互換と判断しない。

### 3. fresh workerへの定義補填

対象:

- [定義のload / cache](../spec/distribution/definition-loading.md)
- [runtime互換性](../spec/distribution/runtime-compatibility.md)

共通bootstrapだけを持ち、UCM / codebaseを持たないworkerを使う。build tool側で新しく定義したデータ型を含むAction objectを送り、未知の型hashの検出、依存の再帰取得、保存、deserialize、workerの自前codeによる実行までを確認する。

少なくとも次を別々に記録する。

- root値と依存closureのpublish手順
- 不足hashの列挙方法
- runtime / codec versionの違いに対する挙動
- 二回目の実行で減少したdefinition transfer
- 取得失敗、依存不足、deserialize失敗のerror内容

`Value.load`等の既存APIだけでstorage連携が完了する前提は置かない。既存の`Remote`等で実現できるか、薄い独自実装が必要かもここで判断する。

### 4. local / remote共通の実行経路

対象:

- [local execution](../spec/execution/local-execution.md)
- [broker protocol](../spec/distribution/broker-protocol.md)
- [hermeticity](../spec/hermeticity/spec.md)

localでbuild tool / broker / workerを別processにし、workerがbuild toolのmemoryやUCMを参照しないことを確認する。その後、endpointとstorage adapterを変えてremoteで同じActionを実行し、Action意味論が変わらないことを比較する。

worker crash、missing object、cancel、timeout、重複依頼を発生させ、観測した挙動を記録する。詳細なretry / dedup / lease semanticsが未決の間は、検証結果を勝手に要件へ格上げしない。

### 5. cache identityと保存

対象:

- [Action Cache identity](../spec/caching/action-cache-identity.md)
- [CAS](../spec/storage/cas.md)
- [retention / GC](../spec/storage/retention-and-gc.md)

同じAction内容がruntimeや定義cacheの状態に左右されず同じkeyになるか、逆にcommand / input / toolchainなどの差がkeyへ現れるかを確認する。serialized Unison objectのcodec変更と長期Action Cache identityを混同しない。

CASではclient側の内容digest、小fileのtree / archive、action-cacheとの分離を検証する。ETagを内容digestとして扱わない。多数小fileについては、総bytesだけでなくrequest数、latency、throughputを記録する。

### 6. 外部Python環境

対象:

- [外部依存](../spec/artifacts/external-dependencies.md)

`pyproject.toml + uv.lock + 固定toolchain`から環境ArtifactTreeを作り、検証 / manifest Actionと後続build / testへ渡す。環境に含まれるfile名やmanifest内容をtarget / graph edgeへ反映する場合に、動的graph拡張の不変条件が守られることを確認する。

### 7. deterministic / chaos実行

対象:

- [Hermit](../spec/determinism/hermit.md)

同一workerと異なるworkerで、stdout、stderr、exit status、artifact digestを比較する。非対応syscallや実行形態が失敗として検出できるか、overhead、chaos seedによる再現を記録する。

native、deterministic、chaosの結果を区別し、固定scheduleでの成功をrace不在の証拠にしない。

### 8. 最近の決定の検証項目

次の項目を、該当する実証とあわせて確認する。

- mise(design候補)でinstallしたtoolが、sandbox内の任意のpathで動くか(relocatableか)。lockfileの完全性の検証と、GitHub APIの利用の影響([toolchainの入手](../design/hermeticity/toolchain.md))。
- macOSで、大文字・小文字だけが異なるpathの衝突と、Unicodeの正規化の形式の違いが、検出・吸収されるか([pathとlabelの規則](../spec/artifacts/paths.md))。
- macOS arm64のbuild toolからLinux x86_64向けにbuildするとき、localのcontainerでdiscoveryが動くか([target discovery](../spec/planning/target-discovery.md))。
- 基盤の環境(libcの版)が異なるworkerの間で、Action keyが分かれ、brokerが適合するworkerだけにdispatchするか([対応platform](../spec/execution/platform.md))。
- cacheの使い方(読み取り専用、使わない)で、Action Cacheへの書き込みが起きないこと([cacheの使い方](../spec/caching/cache-usage.md))。
- 読み取り集合による、discovery cacheとinstantiation cacheの再利用の判定(無関係なfileの変更で無効にならず、読んだfileの変更で無効になること)。
- 同じbuildの中で、同じAction keyのActionが一回だけ実行されること([scheduling](../spec/execution/scheduling.md))。

## 規模と性能の記録

1万〜10万targetまで段階的に増やし、次を機能検証と分けて測定する。

| 領域 | 主な測定対象 |
| --- | --- |
| Source / compile | 取込対象、parse / typecheck時間、独立compile cacheの効果 |
| Target instantiation | graph / IR生成、動的graph拡張、無関係な変更時の再処理、cache hit時間 |
| Runtime | 短命CLI / daemon、interpreter / JIT、definition load時間 |
| Execution | cache hit、worker cold start、並列度、Action分割の影響 |
| Storage | object数、request数、bulk化、latency、cache locality |

測定にはrepository構成、target数、cacheの状態、worker / runtime version、使用backendを添える。初期の小規模PoCが動くことだけをもって、大規模repositoryでのscalesの保証とはしない。

## 検証後の反映

検証で仕様との差異や未検証前提の否定が判明した場合は、計画文書だけを成功扱いに更新せず、該当specの要件・前提・未決事項を見直す。実行手順や測定値など時点依存の記録はspecへ大量に持ち込まず、この領域または実験記録側へ残す。
