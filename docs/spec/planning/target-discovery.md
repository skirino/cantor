# Target discovery

## 目的とscope

静的に書かれたtarget宣言だけに限定せず、sourceや設定から新しいtargetを発見するための共通契約を定義する。

discoveryという言葉は、source / configから必要なtarget群をActionの実行前に得る処理を指す。Actionの生成物を入力にする拡張は、[動的graph拡張](dynamic-graph.md)として区別する。両者の分担は[planning](spec.md#discoveryと動的graph拡張の分担)に従う。discoveryの結果は、read-only queryにも反映される。

## 許可する入力

discovery結果は、次のようなbuild Actionの出力以外の情報から決定できなければならない(Actionの出力を使う場合は動的graph拡張に従う)。

- 現在のsource tree
- lockfileと言語固有のpackage metadata
- 明示的なbuild設定とrepo共通設定
- 対象configuration

どのdiscoveryを実行するかは、queryとpackage規則から決定できなければならない。「どこかのtargetを評価した後で初めて、必要になる未知の全repository探索」を通常経路にはしない。

個々のtargetに依存関係を記述する代わりにsource / import解析を使う場合も、graph確定前の有限なdiscoveryとして構成できる。解析対象の範囲と終了条件を明確にしなければならない。

## discoveryが読むfileと読み取り集合

discoveryは、[source snapshot](../artifacts/source-artifacts.md)の範囲のfileを読む。import解析などのために、BUILD.uで宣言されていないfileを読んでよい。これらはplan構築の入力であり、Actionの入力(Artifact)にはならない。

discoveryは、実際に読んだものを**読み取り集合**として記録する。

- 読んだfileと、その内容digest
- 列挙したdirectoryと、その列挙結果
- 存在を確認して、存在しなかったpath

読み取り集合は、discoveryの結果と対にして保持する。snapshotの外(host全体のfileなど)は読まない。これは[入力隔離](../hermeticity/input-isolation.md)の規約による。記録の実現方法(engineが読み取りを仲介するか、discovery processが申告するか)は[design](../../design/README.md)で決める。

## 実装方式

言語依存のdiscovery処理は、次のどちらでも実現できる。

```text
Unison製rule
  現在のsource / build definitionの評価からtargetを構成

外部discovery process
  source / configを読み、version付きJSON等のTargetSpecを返す
```

外部processが返すJSONの検証は[外部rule process](../language-rules/external-rule-process.md)で定義する。engine coreには言語固有のtarget kindの意味を持ち込まない。

どちらの方式でも、coreへ到達した後のgraph確定手順と実行規則を共通にする。Unison製ruleを選んだ場合は外部JSON protocolを必須にしない。

## discoveryのtoolの入手と実行環境

外部discoveryのtoolは、[toolchainの入手](../hermeticity/network-fetch.md#toolchainの入手)の規則(版の固定、checksumの検証)で入手する。入手は、discoveryの前に行う必要がある。

- toolの入手は、graphを変えず、cacheへtoolを置くだけである。そのため、[read-only query](graph-validation.md)でも行ってよい。read-only queryが行わないのは、buildのActionの実行である。
- discoveryのprocessは、**build toolと同じmachineのlocalで動かす**。remoteのworkerには任せない。discoveryは、読むfileを事前に宣言せずsnapshotの任意のfileを読む(読み取り集合として記録する)ため、Actionのように入力を宣言して送ることができない。
- repositoryのsnapshotは、実行環境へ読み取り専用で提供する。通常のActionと同じ隔離の規約に従う。
- [configuration](../execution/platform.md)の対象platformが、build toolのplatformと異なる場合は、対象platformに対応するlocalの実行環境(たとえば、macOS arm64のbuild toolからLinux x86_64向けのconfigurationを使う場合は、localのcontainer)で動かす。localで動かせないplatformの組み合わせは、errorとする。
- graphに入るActionとしては扱わない。

## 実行と通常Actionの区別

外部discovery processも外部実行だが、compilerやgeneratorによる通常のbuild Actionとは別に扱う。ただし、toolchainのpin、environmentのallowlist、入力の宣言、network取得の禁止などの[入力隔離の規約](../hermeticity/input-isolation.md)は、通常のbuild Actionと同様に適用する。

```text
初期実装での確認:

queryに必要なdiscovery
  ↓
TargetSpec / 依存の取得
  ↓
不足packageの再帰的なdiscovery
  ↓
必要な依存closureを確定
  ↓
通常Actionの実行
```

将来の部分graph単位の実行を含む確定条件は[graph freezing](graph-freezing.md)に従う。

discovery結果はcacheできる。cache入力には、discovery tool digest、argument、対象環境、protocol version等を含める。読んだsource / configは、上の読み取り集合で照合する。詳細は[discovery cache](../caching/discovery-cache.md)で定義する。

## Action出力の利用

generator / compilerのActionを実行し、生成されたfileやmanifestを読んでtarget / graph edge / Providerを追加する処理は、[動的graph拡張](dynamic-graph.md)として許可する。discoveryとは別の経路であり、追加のみ・決定性・検証などの不変条件に従う。出力Artifactの内容digestが実行前には分からないことは問題ではない。

## 失敗の扱い

discoveryが入力を解釈できない、未定義targetを返す、labelを重複させる場合、その結果を確定済みgraphに含めてはならない。初期実装で必要な依存closureを決定できない場合には通常Actionを開始しない。複数のdiscoveryが同じlabelを返した場合、探索順で暗黙に一方を選ばない。graphの検証は[graph validation](graph-validation.md)にも従う。

## 未決事項

- import解析をどこまでdiscoveryの標準経路にするか
- 新しいtargetがさらにdiscoveryを生む場合の反復の制限と終了検出
- packageごとの複数discovery recipeの順序と重複扱い
- localの実行環境(containerなど)の作り方と、snapshotの提供方法(designで決める。入力隔離の規約と、対象platformの規則を満たす)
