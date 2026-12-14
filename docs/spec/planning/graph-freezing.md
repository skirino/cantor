# Graph freezing

## 目的とscope

build / testに必要なgraphを、各Actionの実行前に確定するための要件を定義する。初期実装が採る全依存closure確定後の実行手順と、将来の部分graph単位の実行を区別する。

静的であるとは、repository全体を一括materializeすることでも、targetを静的な宣言fileだけで書くことでもない。**通常のbuild Actionの結果が分からなくても、そのActionに必要な依存関係を確定できること**を意味する。

## Repository graphとbuild graph

```text
repository全体
  必要に応じて評価・発見可能な仮想的なgraph

今回のbuild
  queryに応じて評価・発見し、確定した部分graphの集合
```

確定する範囲は、要求targetから明示された依存をたどり、必要なdiscoveryを適用した依存closureである。graph全体を対象とする明示queryはその対象全域をmaterializeする。

## 確定の単位と実行順

**初期実装**では、要求targetの必要な依存closure全体を評価・発見してgraphを確定し、検証を終えてから、いずれの通常Actionも開始する。

```text
queryに必要な全依存closureの評価 / discovery
  ↓
graphの確定 / 検証
  ↓
準備できたActionの実行
```

**将来のpipeline**では、各Actionについて、そのActionと依存関係を含む必要部分graphを確定・検証した時点で実行を開始できる。確定済み部分graphのActionを、まだ評価していない他のtargetの評価 / discoveryと並行できる。

この場合も、評価 / discoveryの入力はsource、config、package規則等であり、実行済みActionの出力には依存しない。確定済み部分を変更せず、Action結果と無関係な残りのtargetを別の部分として追加・確定する限りでpipelineを許可する。初期実装の順序と将来のschedulingは[execution scheduling](../execution/scheduling.md)にも従う。

## 確定する情報

少なくとも、開始するActionとその依存関係に必要な次の情報が得られていなければならない。初期実装では、これを要求targetの依存closure全体について満たす。

- 必要なtargetの集合とlabel
- target間の依存edge
- 静的に構成するProvider
- 必要なActionの入力Artifact / input root
- 宣言された出力pathまたはArtifactTree
- command、環境、platform、execution / cache policyを含むActionSpec
- 対象configurationとtoolchainなどAction identityに必要な情報

生成Artifactの内容digest、生成file一覧、manifestの内容、test結果はこの時点では不明でよい。これらはActionの結果として後続Actionへ渡す情報であり、graphを再構成する情報ではない。

## Freeze後の不変条件

確定済みの部分graphについて、通常Actionの正常終了・異常終了・出力内容のいずれによっても、次を変更してはならない。

- targetの定義や対応付けられた静的Provider
- 確定済みのdependency edge
- Actionの入力や宣言された出力
- 確定済みのAction間の依存関係

初期実装では依存closure全体を先に確定するため、Action開始後にtargetやedgeを追加しない。将来のpipelineで確定済み部分以外のtargetを追加・評価する場合も、その入力をActionResultとせず、確定済み部分の定義、Provider、edgeを変更しない。

常に維持する制約は、**ActionResultをplanへ戻してtarget、graph edge、Provider、Action間の依存を追加・変更しないこと**である。これは、確定済み部分と無関係なtargetのsource / config由来の評価まで一律に禁止する意味ではない。

## 静的Providerとの関係

Providerの生成は、宣言済みのtarget、入力・出力、静的な値から構成する。Action後のfile contentsを読んでProviderやtarget依存を再計算してはならない。

metadataの段階的な区別は[metadata](../model/metadata.md)で定義する。

## 未決事項

- configurationごとに個別graphを確定するか、configuration依存式をgraph内に残すか
- 部分graphを確定・検証する具体的な粒度と、巨大graphで安全に早期実行開始する方法
- 部分的に確定したgraphを永続evaluation cacheとして再利用する境界
