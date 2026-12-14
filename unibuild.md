# unibuild: 設計方針

## 1. 目的

小さな build engine と、型付き言語上の build plan ライブラリを組み合わせた build system を作る。

中心となる目的は、build 定義、言語 rule、target 間の metadata 受け渡しを単純なプログラミングモデルで表現しつつ、engine core から言語固有の意味を分離することである。

現時点では **Unison を第一候補として検証**する。engine core と execution worker を Unison で実装し、Unison の content-addressed code / value transport を distributed execution に利用する。Haskell は引き続き `Target<P>` と DSL 表現の比較基準とし、Unison 固有の前提は PoC で確認する。

- 汎用 Action を中心に build を組み立てられる
- Action の生成物に型付きの公開情報を関連付けられる
- 言語依存 rule を Unison library または外部 process として実装できる
- engine core は言語固有の target type や compiler の意味を知らない
- target discovery は可能だが、Action の実行結果によって build graph は変化しない
- build / test では、要求された target に必要な部分だけを評価する
- local / remote の双方で、同一の Action 意味論と protocol を使う
- remote execution に Unison object への参照を渡す独自 protocol を利用できる
- 必要に応じて deterministic な Action / test 実行を選択できる

## 2. 設計上の結論

### 採用するもの

- 言語非依存の小さな Unison製 engine core
- 言語依存 rule と core の明確な分離
- Unison製 typed rule 層では、`Target<P>` による型付きの公開情報
- 任意の汎用 Action への Provider の付与
- 言語 rule を Unison library、外部 process + JSON のいずれでも実装できる統一経路
- Action の入力・出力としての Artifact / ArtifactTree
- build 定義と rule library の incremental compile / cache
- query 起点の lazy な target 評価と IR 生成
- 要求 target の依存 closure に限定した静的 graph IR
- graph 確定後の read-only query
- source / config に基づく、graph 確定前の動的 target discovery
- Unison製 build tool と Unison製 worker を接続する、言語非依存の broker
- object storage上の CAS、opaque object、Action Cache と reference-based protocol
- localでも別 process の broker / worker を使う、remoteと同じ実行経路
- Hermit を利用した、選択的な deterministic / chaos 実行の実験

### 採用しないもの

- 単一巨大 build executable を毎回 compile / link する方式
- 全 target を eager に登録してから query や build を開始する方式
- 単一 build のために、無関係な subtree の BUILD 定義まで load / 評価する方式
- Action の出力内容に応じた target / graph edge / Provider の動的追加
- repository 全体を自由に検索し、評価途中の他 target を読む macro
- 言語非依存 core からの直接的な compiler / package manager の呼び出し
- build DSL からの直接的な subprocess / filesystem 副作用
- broker への Provider、build DSL、言語 metadata の解釈の持ち込み
- broker 経由での巨大 object の base64等による転送
- remote execution protocol の中心抽象としての REAPI 必須化
- 全 Action への deterministic executor の一律適用
- DeCl、DetTrace、Antithesis、rr 等を標準 Action executor とすること
- 初期から多数の言語 rule を engine core に組み込むこと

## 3. Unisonを使う構成と責務分離

### core / 言語依存処理の境界と、process の境界は別

言語非依存 core と言語依存 rule を分けることは必須だが、言語依存処理を必ず別 process にすることは求めない。

```text
言語非依存 core
  label / DAG / dependency 解決
  Artifact / Action の共通表現
  graph 評価 / cache / scheduling
  object storage / broker protocol
  local / remote execution

言語依存 rule / adapter
  PythonLibraryInfo 等の固有の型
  固有 attributes の意味と検証
  source / import / package metadata の解析
  target discovery の規則
  言語固有の Action への変換
  compiler 出力や生成物の解釈
```

言語依存部分には、次の二つの実装を認める。

```text
Unison製 typed rule ──┐
                     ├─→ 共通 TargetSpec / ActionSpec ─→ engine core
外部 process + JSON ──┘
```

Unison製 rule であれば `Target<PythonLibraryInfo>` のような typed API をそのまま保てる。外部 process を使う場合は、JSON decoder / validator を含む言語依存 adapter で検証し、共通表現へ正規化する。engine core が `python.library` 等の固有 attributes を直接解釈することは避ける。

外部 process + JSON を選んだ場合には、実行時 schema 検証と versioned protocol が必要になる。これは plugin 的な境界を許容する選択であり、Unisonだけで実装する場合に protocol が必須ということではない。どちらを選んでも core の設計が変わらないようにする。

### graph 構築と Action 実行の境界

```text
target discovery / graph 構築
  Target / Artifact / Action を記述し、静的な build plan を作る

Action 実行
  engine が確定した Action IR を executor に渡した場合だけ行う
```

build 定義や言語 rule から通常の build Action を直接起動しない。target discovery のための外部 process は通常の build Action とは別に扱い、cache 可能な configuration / discovery 処理として実行を制限する。

Unison実装では、plan構築を `Build` 相当のabilityに限定し、そのhandlerでgraphへの追加とmemoizationだけを許可する構成を試す。`IO`やraw subprocessをplan 作者へ直接公開せず、Actionとして宣言されたものだけをexecutorへ渡す。abilityによる制限は言語内の構造化のためのものであり、OS security sandboxではない。

「macro と plugin は同じ言語禁止ではないが権限が異なる」という段差を必要以上に増やさず、「純粋な plan 構築と、engine による外部実行」という境界を基本にする。

### UCMと実行runtime

Unison source の parse / typecheck / compile には UCM 相当の frontend が必要だが、compile済み program の実行には UCM は不要である。UCMで `.uc` へ compileして `unisonrt` で実行する方法と、bundleによって self-contained executable を作る方法がある。現状、bundleは experimental なので利用前に動作確認する。

```text
開発 / compile環境
  UCM
    ↓ compile / bundle
build tool / execution worker
  Unison runtime（UCMなし）
```

言語依存 target の多くを外部 discovery で作る構成なら、query ごとに全 BUILD 相当 fileを Unison source として UCMへ投入する必要はない。UCMは主に engine、worker、Unison製 rule の開発・compileに使う。

中央の任意の `.u` 群を事前に UCM project へ取り込み、query時に definition名で選択評価する方式は、小規模 PoC では扱いやすい。ただし、cold時に全 build source をparse / typecheckする可能性があり、package単位の lazy load 要件とは別物である。

`BUILD.u` 相当の lazy load が必要なら、query labelから source fileと、その typecheckに必要な package依存を一意に決める規則が必要になる。Unisonには通常の file import model ではなく definition / hash によるmodelがあるため、取り込み前のpackage依存はloader側で管理する。

参考: [`unisonrt` README](https://github.com/unisonweb/unison/blob/release/2.0.2/unison-runtime/unisonrt/README.md), [Unison projects](https://www.unison-lang.org/docs/projects/), [UCM commands](https://www.unison-lang.org/docs/ucm-commands/)。

## 4. 中心となる抽象: `Target<P>`

Unison製の typed rule 層では、target は label と宣言時 attribute の集合だけでなく、型付きの公開情報を持つ値として扱う。これは言語固有 rule の内部表現であり、言語非依存 engine core にはそのまま持ち込まない。

概念的には次の形である。

```haskell
data Target p = Target
  { targetId   :: TargetId
  , publicInfo :: p
  }
```

言語 rule は通常の関数になる。

```haskell
pythonLibrary
  :: PythonLibrarySpec
  -> Plan (Target PythonLibraryInfo)
```

利用側は、label から repository 内の target を検索して辞書を読むのではなく、`Target` の値を直接使う。

```haskell
lib <- pythonLibrary spec

generated <- codeGenerator GeneratorSpec
  { inputSources = pythonSources (publicInfo lib)
  }
```

公開情報として想定するのは、生の attribute よりも、consumer が必要とする意味ある interface である。

- `PythonSources`
- import paths
- dependencies
- compile artifacts
- package artifacts
- entry points

手書き source、generator、外部 package のいずれから生成されたものでも、同じ `PythonLibraryInfo` を公開できれば、consumer は生成経路を意識しなくてよい。

### core側の共通表現と外部 rule

engine core は `Target<P>` の `P` を解釈せず、依存解決と実行に必要な共通表現だけを扱う。

```text
TargetSpec
  label
  kind / kind version
  attributes
  dependencies
  declared artifacts
  actions
```

外部 process から target を追加する場合、version付きの JSON を返す。

```json
{
  "protocol_version": 1,
  "targets": [
    {
      "label": "//app:lib",
      "kind": "python.library",
      "kind_version": 1,
      "attributes": {
        "sources": ["app/main.py", "app/util.py"],
        "dependencies": ["//core:lib"]
      }
    }
  ]
}
```

この検証は言語依存 adapter が担う。必須属性、各属性の型、unknown field、依存 label、labelの重複などを検証し、coreには検証済みの共通表現を渡す。実行時に得た `kind` 名だけから、任意の型 `P` を持つ `Target<P>` を自動復元できるとは限らない。Unison製 rule で `P` を活用する場合と、外部 JSON を検証する場合の保証の違いを区別する。

### 汎用 Action と Provider

`genrule` 相当の汎用 Action が file list だけしか返せない、という制約を設けない。概念的には、次の API を用意する。

```haskell
runAction
  :: ActionSpec
  -> ProviderSpec p
  -> Plan (Target p)
```

`ActionSpec` は command、入力 Artifact、宣言された出力、environment、cwd、platform、cache 方針を持つ。

`ProviderSpec p` は、宣言済みの入力・出力・静的な値から `p` を構成する。実行後の file contents を読んで `p` を決めることはできない。

言語専用の wrapper が必要になったとしても、それは engine 内の特別な機能ではなく、通常のライブラリ関数として定義する。

## 5. metadata の 3 段階

### A. plan 構築時に確定する公開情報

例:

- source を表す Artifact
- public headers
- import paths
- 宣言された output paths
- dependencies

これらは `Target<P>` の値として必要時に参照できる。

### B. graph の検査や集計で得られる情報

例:

- graph-wide な依存関係
- unused target
- 出力の重複
- cycle
- 統計

基本的には、今回必要な graph IR が確定した後の read-only query として扱う。repository 全体の集計を要求した場合は、その query の対象範囲を load / 評価する。

### C. Action を実行しなければ分からない情報

例:

- 生成された file 一覧
- manifest の内容
- 生成物自体の内容
- テスト結果

これらは Artifact として後続 Action に渡す。target の追加、graph edge の変更、Provider の再計算には使用しない。

metadata を plan 構築のためだけに参照することと、その target の全 artifact を Action input にすることは区別する。実際に Artifact を command input に加えた時点で、実行時の依存になる。

## 6. query 起点の lazy evaluation

### 基本要件

build / test の初期化コストは、repository 全体の規模ではなく、**要求 target の依存 closure、repo 共通設定、必要な rule library、変更・cache の状態に比例すべき**である。

概念的には、次を目指す。

```text
Cost(build target)
  = repo 共通設定の必要な処理
  + 必要な package discovery
  + 依存 closure 内の未 cache module の compile
  + 依存 closure 内の必要な target 評価
  + 必要な Action の実行
```

次の形は取らない。

```text
Cost(build target)
  = repository 内の全 BUILD の compile / link / 評価
  + 必要な Action の実行
```

「指定 subtree だけで処理できる」は、物理的な subtree だけを読むという意味ではない。依存先が別の subtree にあれば、その package 定義も必要になる。正確な scope は、**要求 target から明示された依存をたどった閉包**である。

`build //...` や repository 全体の検査など、明示的に全域を対象とする query では、全域の評価が必要になる。

### 評価手順

```text
query / target pattern
  ↓
repo 共通設定と target 名の解決
  ↓
対象 target を含む package の特定
  ↓
Unison製 build definition の評価、
または必要な外部 discovery process + JSON decode
  ↓
対象 target の TargetSpec / Target<P> を得る
  ↓
dependency の target ID を発見
  ↓
未評価の dependency / discovery を再帰的に解決
  ↓
必要な依存 closure の graphを確定 / freeze
  ↓
静的 graph IR の検証と Action 実行
```

target discovery を終えてから通常の build Action を開始する。複数回の source / import解析で target を追加する場合も、graph確定前の有限な discovery として扱えるが、scopeと終了条件を明確にする。確定後の import解析や Action 出力をgraphへ戻すことはしない。

各 target の評価と各 package の discovery は target ID / discovery key 等で memoize し、同じ対象が複数の dependency から参照されても一度だけ評価する。

Unisonはstrict評価が基本であり、明示的なthunkで遅延する。したがって、target function / definitionを必要時に評価する仕組みとmemoizationを明示し、language全体のlazy評価を前提にしない。対象definitionをdiscoveryで追加しても、全targetを即時評価する実装にはしない。

無関係な target を最後にまとめて strict な全 target list へ登録する API は取らない。lazy評価があっても、全 target を生成・収集してから評価する構造ではこの要件を満たせないため、**中心 API を query 起点の target instantiation にする**。

### 動的 target discovery の制約

外部 process からの動的 target 追加は、次を満たす場合に認める。

- source、lockfile、明示設定など、build Action の出力以外から決定できる
- どの discovery を実行するかが、queryとpackage規則から決定できる
- discoveryで生成したtargetも含め、必要な依存closureを通常Action開始前に確定できる
- label重複、未定義dependency、cycle、attribute検証を実行前に行える

次は認めない。

```text
generator / compilerのActionを実行
  ↓
出力内容を読む
  ↓
新しいtarget / graph edge / Providerを追加
```

Artifact出力の内容 digest が実行前には分からないこと自体は問題ない。出力 path / ArtifactTree / target / graph edge を事前に宣言できればよい。

discovery tool は外部 process として実行するが通常の build Action とは分離し、入力 source / config snapshot、tool digest、argument、対象環境、protocol version 等でcacheする。discovery結果も、後で独立した cache 層として扱う。

### 「静的 graph」の意味

静的であるとは、**Action の実行結果が分からなくても、対象 target の依存関係を確定できる**ことである。repository 全体を一括して materializeするという意味でも、静的に書かれた target 宣言しか許さないという意味でもない。

```text
repository 全体
  必要に応じて評価・発見可能な仮想的な graph

今回の build
  query に応じて評価・発見し、確定した部分 graph
```

graph確定前に必要な依存先をlazyにload / discoveryすることは許可する。一方、graph確定後にAction出力を読んで別の build 定義を評価したり、graph を変更したりする feedback は許可しない。

### graph 検査の scope

cycle や出力の衝突などの検査は、原則として今回 materialize した依存 closure に対して行う。repository 全体の検査は明示的な full graph query とする。

全 target を毎回列挙しなくても命名衝突を管理できるよう、label / package 由来の output namespace、content addressed artifact などを利用する。

## 7. compile cache、discovery cache、evaluation cache、Action Cache

次の処理を分離する。

| 処理 | 内容 |
| --- | --- |
| 定義の compile | BUILD 相当の module や rule library を機械語、bytecode、中間表現などにする |
| target discovery | 必要な source / config から target 群と依存を発見する |
| target 評価 | 指定された target と依存を計算して `Target<P>` / `TargetSpec` を得る |
| IR 生成 | 必要な node / edge を graph IR に出して確定する |
| Action 実行 | Action IR を executor に渡して結果を得る |

cache も purpose 別に考える。

- compile cache: source module、rule library の interface、Unison definition hash 等から作る
- discovery cache: source / config snapshot、tool digest、argument、実行環境、protocol version 等から作る
- evaluation cache: target ID、定義の version、configuration、依存するdiscovery結果等から作る
- Action Cache: command、入力、toolchain、platform、execution policy、Action protocol version等から作る
- definition cache: workerが取得した serialized definitionの依存closureをhashでcacheする

小さな build CLI と、長寿命の evaluator / compiler を分離してもよい。build tool の形態は自由だが、repository 全体を単一 executable に compile / link することを実行の前提にはしない。Unisonのinterpreter / JIT性能を評価するためにも、短命CLIと長寿命daemonを測定対象として比較する。

調査時点のUnison 2.0.2では、LLVM JITはexperimental・default offであり、通常modeは100回呼出後にcompileする。disk cacheもなく短命queryでは恩恵が小さい可能性がある。典型的なcodeについてinterpreter比5〜10倍という説明は、build workloadでの実測値ではない。affine ability handlerはJIT対象だが、非affine continuation、`IO`、`Code` / `Value`等ではinterpreterへ戻るため、Build / graph handlerは単純な設計を先に試し、効果を測定する。

Unisonの content-addressed code は compile cache と code配布を簡潔にする一方、名前ではなくdefinition hashでの同一性を基本とする。別libraryが同名・同形に見えるProvider型を持っていても、それが自動的に型互換になるとは限らない。独立module間の`Target<P>` とProvider互換性、変換、error表示は実験で確認する。

workerへのcode配布cacheと、長期保存するAction Cacheのidentityは混同しない。Unisonのserialize formatやruntime変化によって、無関係なAction Cache invalidationが起こらないよう、Action Specには安定したcanonical表現を用意する。

### repo 共通設定の制約

次の構造を通常の build の必須経路にしない。

- root が repository 内の全 package を import する
- 全 target を集めた global registry を必須入力にする
- 通常の build から repository 全体の検索を行う
- repo 全体設定への全変更が、全 package の無条件な再 compile を必要とする

正規の依存方向は、各 target 定義から必要な rule library や dependency への参照である。

## 8. Artifact と外部依存

directory 全体を一つの ArtifactTree として扱えるようにし、出力 file 名が実行前には分からない generator や package 展開を扱えるようにする。

言語固有の source 型も、必ずしも静的な file list には限定せず、「この ArtifactTree を Python source として扱う」のような意味を持たせる。

外部 Python 環境は、`pyproject.toml + uv.lock + 固定 toolchain` から一括して作る例を基本形とする。

```text
環境生成 Action
  ↓
PythonEnvironment ArtifactTree
  ↓
検証・manifest 生成 Action
```

取得後の個々の file に応じて target や graph edge を追加しない。実行時に得た manifest は、後続 Action の入力として使用する。

Action の分割は rule 作者が選ぶ。小さな Action を多数 remote 実行する overhead と、大きな Action 全体を再実行する cost の双方を考慮する。build plan 上で完結する小さな純粋計算まで、無理に remote Action にはしない。

## 9. engine、broker、executor

### 全体構成

build tool と execution worker は Unison で実装する。broker は TypeScript 等で実装でき、serialized Unison object の中身には関知しない。大きな値やArtifactをbroker経由でinline転送せず、object storage上の実体への参照を受け渡す。

```text
query起点の build 定義 / target discovery
  ↓ lazy load / 必要な評価
Target / Provider / Artifact / 必要範囲の静的 graph IR
  ↓
Unison製 engine / scheduler
  ↓ Action objectの参照を含む依頼
broker（TypeScript等）
  job状態 / lease / retry / cancellation / routing
  ↓
Unison製 execution worker
  未知の型・codeの依存を補ってdeserialize
  command / compiler / test等を実行
  ↓
ActionResult / CAS artifacts / serialized object参照


build tool / broker / worker
  ↓ 実体の読み書き
object storage
  Artifact CAS / serialized Unison objects / Action Cache
```

REAPI互換は必須とせず、Unisonのcode / value transportを使った独自protocolを第一候補とする。一方、Action identity、CAS、出力回収、retry、cancellation、timeout、worker資源、sandbox等の意味論はREAPIを使わなくても必要である。必要になれば、共通Action IRからREAPI adapterを後付けできる。

### Action IRとbroker envelope

Action Cacheと外部実行のため、少なくとも次を持つ安定した表現を用意する。

```text
ActionSpec
  command argv
  input root digest
  declared output paths / ArtifactTree
  environment / cwd
  platform / worker requirements
  timeout
  executor / tool identity
  execution / cache policy
```

```text
ActionResult
  exit status
  output digests
  stdout / stderr reference
  execution metadata
```

brokerには、payloadを解釈しない制御情報だけを切り出す。

```text
BrokerEnvelope
  job ID / attempt
  Action object reference
  worker pool / scheduling requirements
  lease / deadline / cancellation
```

payloadのschema evolutionまではbrokerに持ち込まない。ただし、brokerのprotocol versioning、runtime / codec互換性、認証、権限は別途管理する。Unison definitionのhashは有用だが、これらの運用上のversion管理を全て代替するものではない。

### 未知の定義の同期

Unisonの公式modelでは、送信側がbytecode treeを渡し、受信側が不足するhashを調べて要求し、依存を同期してcacheする。今回は、この定義補填先を共有object storageに寄せる構成を試す。

build tool側は、serialized root値だけでなく、そこから参照されるterm / typeと依存closureをhashで取得可能な形でpublishしておく。workerが未知hashを検出したときには、その参照先をstorageから取得する。root値とその依存closureをどうpublish / cacheするかも実装対象であり、root serialized objectだけで全環境が自動的に作られるとは仮定しない。

```text
workerに未知の type / code hashが現れる
  ↓
object storageから定義を取得
  ↓
その依存hashも再帰的に補う
  ↓
deserialize / 実行
  ↓
worker localのdefinition cacheへ保存
```

workerへ全言語ruleと全target typeを事前bundleする必要はない。workerには共通protocol、broker / storage client、deserialize、依存補填、process実行のbootstrapだけを持たせる。

UCMなしの `unisonrt` / bundleで、不足hashの列挙・取得・保存・deserializeまで実現できることは、この設計の重要な未検証前提である。`Value.load`等を呼ぶだけでR2へ自動接続されるわけではなく、同期protocolとstorage adapterは自作する。runtime version、serialize format、hashで補える依存範囲を実験で確かめる。

参考: [The big idea: distributed programmingとtyped durable storage](https://unison-lang.org/docs/the-big-idea)。

### storageの論理分離

同じobject storage基盤を使っても、少なくとも次を区別する。

- `cas/`: 通常file、ArtifactTree manifest、Action outputなどの不変bytes
- `unison-objects/`: serialized value、code、依存定義、evaluation cacheのopaque bytes
- `action-cache/`: Action keyからAction Resultへの対応

Unisonの高級な値transportにはopaque objectを使い、長期保存のAction keyには安定した`ActionSpec`のcanonical digestを使う。object referenceには digest、size、codecに加えて必要なruntime compatibility情報を付け、bucket全体のdata placement / jurisdictionも運用で検討する。

client側で内容digestを計算・検証し、ETagを汎用CAS digestと同一視しない。巨大objectのbase64 JSON埋め込みは避け、object storageからの直接download、stream、bulk処理を使う。多数の小fileでは操作回数を減らすため、ArtifactTree manifest、archive、bulk uploadを検証する。

定義、CAS、cache objectのGCには参照関係とretention policyが必要である。brokerが全payloadを解釈しないため、各storeのownerとrootを設計しておく。

### Cloudflareを利用する案

| 役割 | 候補 |
| --- | --- |
| CAS、blob、Action Cacheの永続storage | R2 |
| 認証、routing、submission、結果取得API | Cloudflare Workers |
| job状態、dedup、lease、worker coordination | Durable Objects |
| 実際のAction実行 | Unison workerを動かすcontainer / host。Cloudflare Containersも候補 |

Cloudflare Workersという名前と、build systemのremote workerは区別する。通常のWorkersはbrokerに向き、compiler等は別の実行workerとして起動する。Cloudflare Containersは任意言語・runtime、full filesystemを扱えるため、Unison workerの実行先としても検証する。container diskは原則ephemeralなので、worker cacheのwarmnessと失効を考慮する。

R2はS3 APIのconditional writeをサポートし、CASのcreate-only put等に利用できる。Durable Objectは調整に使い、全buildを単一のglobal objectへ集中させることで bottleneck を作らない。初期はbuild単位等のshardを選び、後から分割できるようにする。巨大なbytesはDOに置かず参照だけを扱う。単一のR2 bucketが単一regionにあるわけではないため、workerとの距離とlatencyは実測する。

local開発ではMiniflare / workerdとlocal resourceを使えるが、cloud側のlatency、cold start、cache locality、資源limit、障害、認証を完全には再現しない。性能と障害についてはdeploy後にも測る。

参考: [R2 conditional operations](https://developers.cloudflare.com/r2/api/s3/conditional-operations/), [Durable Objects](https://developers.cloudflare.com/durable-objects/what-are-durable-objects), [Cloudflare Containers](https://developers.cloudflare.com/containers/), [Workers local development](https://developers.cloudflare.com/workers/local-development/)。

### local-onlyの実行

localをin-process function callに省略せず、別process経路を利用する。

```text
build tool process
  ↕ broker protocol
local broker process
  ↕ broker protocol / object reference
local execution worker process

各processが参照するlocal disk object store
```

共有diskによるcopy最適化は可能だが、workerがbuild toolのmemoryやUCMへ暗黙にアクセスできることには依存しない。同じbroker protocolとserializationを使えば、definitionの不足、deserialize失敗、worker crash、retry、cache判定をlocalでも確認できる。local storeと、RustFS等のS3-compatible storeを選択できる構成も考えられる。RustFSを使う場合、実際に使うS3 APIの互換性はcontract testで確認する。

localからremoteへの切替は、brokerとobject storeのendpoint / adapter差替を基本にし、Actionの意味論は変えない。

### executionの進行

初期は、要求された依存closureの評価・discovery後に必要なActionを実行すればよい。将来的には、graph確定済みの準備できたActionを先に実行し、評価と実行をpipeline化してもよい。これはAction結果をplanに戻すdynamic graphではない。

### hermeticity

remote executionやUnisonの型付きobject transportだけでhermeticityは保証されないため、以下をbuild system側の規約とする。

- toolchain を明示的な入力にする
- container image を digest で固定する
- environment variable を allowlist で渡す
- host working tree を暗黙の入力にしない
- network 取得を専用 Action と lockfile で管理する
- worker 固有の path や状態を生成物へ混入させない

## 10. deterministic / chaos 実行

Linux x86_64 では、Hermit を選択的な実行 policy として実験する。build system 全体の成立条件や必須 backend にはしない。

```text
ExecutionPolicy
  = Normal
  | Deterministic HermitConfig
  | Chaos HermitConfig Seed
```

execution worker / container は filesystem、外部入力、実行権限を制御し、Hermit はその内部で時刻、乱数、thread schedule 等を制御する。Hermit は security boundary でも、host file の変更や外部 network を自動的に排除するものでもないため、単独の sandbox にはしない。

Hermit の binary / resources / version、epoch、RNG seed、scheduler seed、backend、各種設定も Action key に含める。

対応範囲と performance は実 workload で検証する。初期は codegen、flaky test、reproducibility 確認、故障実行の debug 等へ限定し、全 Action へ一律適用しない。Action 内の大規模並列 build を一つの deterministic Action にするより、独立した Action を外側の engine で並列実行する構成を優先する。

test は次を区別できるようにする。

- native: 実際の並列性・performance を確認する
- deterministic: 固定 seed / schedule で再現性を確認する
- chaos: 複数の再現可能な schedule を探索する

`test + seed` を独立 Action にすれば、chaos 探索も cache・並列実行できる。固定 schedule で毎回成功することは、race がないことの証明ではないため、deterministic test と探索用 test を混同しない。

DeCl は deterministic な machine code と専用 runtime API の基盤であり、通常の Linux build / test をそのまま包む代替 executor ではない。rr は record 後の replay には有用だが、初回実行の determinism を保証しない。これらは標準実行経路に入れず、将来の研究・debug 統合の参考とする。

## 11. PoC と実装段階

PoC では repository や言語機能の規模を小さくしてよい。一方、全 target の eager 登録を前提とする中心 API を採用すると後の設計変更が大きいため、query 起点の評価は初期から意識する。また、全 workerに全ruleを事前bundleしてしまうとUnisonの主要利点を検証できないため、未知definitionの補填は早い段階で試す。

### 第 1 段階: core IR と query起点の評価

- 言語非依存の `TargetSpec`、Artifact、Action IR を定義する
- Unison製 rule用の `Target<P>` と言語依存adapterの境界を確認する
- 単一 query に必要な target だけを評価する
- 依存 closure に対する cycle、重複 output、未定義参照の検証と graph dump
- `//app:test`以外の無関係な subtreeを評価せず、共有依存をmemoizeできるか確認する
- UCMでのsource更新、typecheck、definition解決、engine評価の経路を実験する

### 第 2 段階: discovery と二つの rule 実装方式

- 同じtargetをUnison製typed ruleと外部 process + JSONの双方で生成する
- coreが同一の正規化済みgraph / Action IRを得られることを確認する
- graph確定前に動的targetを追加し、確定後には追加できないことを確認する
- generator Action が `PythonLibraryInfo` 等を公開できる Unison製 rule pathを確認する
- `pythonLibrary` / `pythonTest` 等が、手書きとgeneratorのtargetを同じ扱いで利用できることを確認する
- discovery cacheと通常Action Cacheを分けたinvalidationを確認する

### 第 3 段階: local broker / workerと動的 code補填

- build tool、別processのbroker / worker、local disk object storeでActionを実行する
- opaque object referenceをbrokerで中継する
- 言語ruleを持たないfresh workerを、UCM / codebaseなしで起動する
- build tool側だけに定義した新しいtarget type / Action typeをworkerへ送る
- workerが未知のterm / typeの依存closureをstorageから補い、deserializeして実行できることを確認する
- 二回目にdefinition transferがcacheで減ることを測る
- definition cacheを含まないAction Cacheのkeyがruntimeを跨いで安定することを確認する

### 第 4 段階: remote execution / cache

- local protocolを変えずにobject storageとremote workerへ接続する
- 入力tree、command、output指定からAction CacheとCASへ保存・回収する
- worker crash、missing object、deserialize失敗、retry、cancellationを試す
- Cloudflareを採用するなら、Workers / Durable Objects / R2へ接続する
- Cloudflare Containers上のUnison workerも検討し、cold start、cache locality、ephemeral diskの影響を測る
- REAPI互換は初期の必須scopeにしない

### 第 5 段階: 外部 Python environment

- `pyproject.toml + uv.lock` から環境 ArtifactTree を作る
- 検証と manifest 生成を Action として構成する
- 環境全体を後続 build / test の入力として使う
- 出力内容をtarget discoveryへ戻さないことを確認する

### 大規模化・測定の段階

1万〜10万targetまで、機能だけでなくI/O含めて測る。

- package / module 単位の independent compile cache
- source更新からparse / typecheckまでの時間
- definitionのcode loadと依存補填時間
- graph評価とIR生成時間
- 新規process / daemon、interpreter / JITの比較
- discovery cache、evaluation cache、Action Cacheのhit時時間
- 無関係定義変更時の再処理量と、無関係subtreeをloadしないこと
- 独立rule module間のProvider互換性とerror表示
- 多数の小fileに対するR2 / local storeの操作回数、latency、throughput
- object / code / cacheのGCとretention
- 評価と実行の pipeline 化

### Hermit実験

- 同一 worker で stdout、stderr、exit status、artifact digest を比較する
- 異なる worker / kernel / CPU で比較する
- 非対応 syscall や実行形態が fail closed になるか確認する
- 実行 overhead を測る
- chaos seed で発見した問題の再現を確認する

## 12. 残っている課題

### Unison固有の実証項目

- `unisonrt` / bundleで unknown definitionの補填とdeserializeをどこまで通常のUnison libraryで構成できるか
- definition hashとserialized bytesを、storage上でどう対応付け、依存closureを列挙・cacheするか
- workerとtoolを更新する際のruntime / codec互換性をどう示すか
- UCM source frontendとの統合をCLI、MCP、薄いHaskell adapterのどれで実現するか
- `Target<P>` を別々のrule library間で受け渡す際の型互換性とerror表示
- Unisonのinterpreter / JITと長寿命engine daemonで十分な性能が出るか
- opaque objectをdeserializeしてcodeを実行するworkerの信頼境界と、compiler等を動かすOS sandboxの設計
- `Remote`等の既存libraryをそのまま利用できるか、独自broker向けの薄い実装が必要か

### build modelの未決項目

- `select`、cross compilation、configuration をどう表現するか
  - 初期は単一の明示的 configuration に限定できる
  - configuration 依存の式にするか、configuration ごとに部分 graph を構成するかは未決
- package labelから適切な `.u` / external discovery recipeを一意に特定する構造
- `BUILD.u`方式と中央集約方式のどちらを採用するか、またはqueryとdefinition mappingを揃えて併用するか
- 動的target discoveryの反復範囲と、import解析をどこまで認めるか
  - graph確定前に必要closureが有限に確定し、build Action出力に依存しないことは維持する
- Unison製typed ruleと外部JSON adapterに、それぞれどの機能を持たせるか
  - core / ruleの論理境界は維持するが、process化は必須にしない
- evaluation cacheの依存追跡と invalidation をどう実装するか
- Providerの公開範囲を、consumerの必要に応じてどこまで狭めるか
- ArtifactTreeから言語別sourceを解釈する検証規約
  - 通常Actionの検証結果をgraph構築へ戻さない前提は維持する
- rule library、repo共通設定、package / discovery定義のcache keyと更新範囲
- Actionキーのcanonical表現、`ActionSpec`のversioning、runtime変更時の互換性
- broker / storageの異常系、結果整合性、duplicate Actionのdedup、leaseの粒度
- remote workerとworker localのcode cacheをどの単位でGCするか

## 13. Bazel / Pants に感じた pain points

中心となる不満は、「生成された source file を一切利用できない」ことではない。**汎用 Action の生成物に必要な Provider を直接付けて、その公開情報を通常の値として後続の build 定義へ渡しにくい**ことである。

### 汎用 Action と言語別 Provider の間の段差

- Bazel の標準 `genrule` では、生成物を file 群として consumer に渡せる一方、`PyInfo` のような言語別 Provider を自由に構成して返すには、Action 登録と Provider 返却を行う独自 Starlark rule が必要になる。
- Pants 2.33 の標準 `shell_command` は出力を `FileSourceField` として生成する。Python source として消費するには `experimental_wrap_as_python_sources` などを挟み、用途に合う wrapper がなければ plugin 側での対応が必要になる。
- その結果、「generator は汎用 Action で十分なのに、言語 rule の consumer に合わせるためだけに独自 rule や wrapper を追加する」という boilerplate が生じる。問題は処理の実行速度より、target と Provider を構成するための抽象化・表現力である。

### macro / build 定義から参照できる metadata の制限

- Bazel の macro は target を宣言できるが、analysis 後の dependency の Provider を読めない。`native.existing_rule()` 等は主に同一 package 内の宣言時 attribute を読む仕組みであり、 arbitrary な他 package の分析結果を通常の値として受け渡す仕組みではない。
- Pants の BUILD macro は target 宣言のための軽量な仕組みで、複雑な metadata 処理は engine の typed rules API を使う plugin 側に回す設計になっている。
- いずれも、build 定義側で欲しい metadata が見つかっても、そこから任意の Action や言語別 Provider を同じ世界の関数として組み立てにくい。

### rule 作者と build 記述者の世界の分離

Bazel は macro と rule の双方を Starlark で書けるが、loading / analysis / execution で利用できる情報と操作は分かれている。Pants でも BUILD macro と engine plugin は役割が異なる。

このため、言語 rule と custom rule の知識だけでなく、各 system の phase、field、Provider、 intrinsic API に合わせた拡張方法も必要になる。今回の構想では、coreへ言語専用の特権機能を持ち込まず、言語依存処理を通常のrule libraryとして分離する。Unison製ruleではbuild定義と同じ言語の通常の関数として書き、外部 processが適する場合には、同じcoreに接続するversioned JSON adapterとして扱う。

### pain point としない点

- Bazel では `py_library.srcs` が generated source files を許容し、静的に指定できる生成 file を `genrule` から渡せる。
- Pants 2.33 では `shell_command -> experimental_wrap_as_python_sources -> python_tests` による生成 Python source の import が動作することを確認した。
- したがって、課題は生成 source の可否や file の再生成ではなく、**任意の Action 結果に言語別の意味を与え、必要な公開情報を直接構成・参照できるか**である。
- phase 分離や rule API の責務分割には依存追跡、incremental evaluation、並列化上の利点がある。この構想は、それらを全て否定するのではなく、`Target<P>` と静的 IR、query 起点の lazy evaluation によって、別の形で両立させることを目指す。

参考: [Bazel rules](https://bazel.build/extending/rules), [Bazel native module](https://bazel.build/rules/lib/toplevel/native), [Pants macros](https://www.pantsbuild.org/stable/docs/writing-plugins/macros), [Pants `experimental_wrap_as_python_sources`](https://www.pantsbuild.org/stable/reference/targets/experimental_wrap_as_python_sources)。

## 14. 設計の要約

この build system は、BUILD 用 DSL と特権的な plugin 機構を備えた大きな build tool ではなく、以下を組み合わせたものを目指す。

1. 言語非依存のgraph解決、cache、scheduling、executionを担当する小さなUnison製core
2. 言語依存処理を担うUnison製rule library / 外部 process + versioned JSON adapter
3. Unison製rule内では、任意 Action に型付き Provider を付けられる `Target<P>`
4. queryから必要な依存closureだけをlazyに評価・発見するincrementalなfrontend
5. graph確定前のtarget discoveryを許しつつ、Action結果によっては変化しない静的graph IR
6. build tool / broker / workerを別processとし、object実体への参照を渡すlocal / remote共通protocol
7. Unison製workerが未知の定義をobject storageから補ってdeserializeするcode配布model
8. 必須ではない、選択可能なdeterministic / chaos実行

重要なのは、「静的 graph」と「build のたびに repository 全体を評価すること」が同義ではなく、「動的 target discovery」と「Action結果によるgraph変更」も同義ではないという点である。静的性はAction結果をgraphへ戻さないことで確保し、scalabilityはquery起点のlazy load / discovery / evaluationとindependent compile / cacheで確保する。

Unison採用の決定的な利点は、BUILDをUnison sourceだけで書くことではなく、**build toolとworkerの間で型付きの値・codeとその依存を動的にやり取りできる可能性**にある。fresh workerへの未知definition補填、UCMなしの実行、実workloadでのruntime性能を、想定の中心として実証する。
