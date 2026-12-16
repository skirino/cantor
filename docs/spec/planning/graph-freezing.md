# Graph freezing

## 目的とscope

各Actionの実行前に、そのActionに必要なgraphを確定するための要件を定義する。確定は一度に行うとは限らず、[動的graph拡張](dynamic-graph.md)により段階的に追加される。

確定済みであるとは、repository全体を一括materializeすることでも、targetを静的な宣言fileだけで書くことでもない。**そのActionと推移的な依存関係が確定・検証済みであり、以後変更されないこと**を意味する。

## Repository graphとbuild graph

```text
repository全体
  必要に応じて評価・発見可能な仮想的なgraph

今回のbuild
  queryに応じて評価・発見し、確定した部分graphの集合
```

確定する範囲は、要求targetから明示された依存をたどり、必要なdiscoveryを適用した依存closureである。graph全体を対象とする明示queryは、source / definition / discoveryの対象全域を評価する。ただしqueryはActionを実行しないため、動的拡張は評価しない([read-only query](graph-validation.md))。buildでは、動的拡張がある場合、closureは拡張の評価によって広がる。

一つのbuildは単一のconfigurationを使う。graphは、そのconfigurationに対して確定する([configurationの選択](../execution/platform.md#configurationの選択))。

## 確定の単位と実行順

通常Actionは、そのActionと推移的な依存関係が確定・検証された時点で開始できる。

```text
queryに必要な依存closureの評価 / discovery
  ↓
部分graphの確定 / 検証
  ↓
準備できたActionの実行
  ↓
(拡張点の入力Artifactが確定したとき)
動的拡張の評価 → 追加分の検証 → 部分graphへ追加
  ↓
追加されたActionの実行 …
```

動的拡張を使わないbuildでは、依存closure全体を確定・検証してからいずれのActionも開始する実装でもよい。これは最適化の選択であり、確定済み部分以外の評価 / discoveryとAction実行を重ねる場合も、次の不変条件に従う。実装順序と並行化は[execution scheduling](../execution/scheduling.md)にも従う。

## 確定する情報

開始するActionとその依存関係に必要な次の情報が得られていなければならない。

- 必要なtargetの集合とlabel
- target間の依存edge
- Provider(拡張待ちの部分があれば、その旨)
- 必要なActionの入力Artifact / input root
- 宣言された出力pathまたはArtifactTree
- command、環境、platform、execution policyを含むActionSpec(入力はArtifact参照で、内容digestは持たない)
- 対象configurationとtoolchainなど、Action keyの材料のうちplan時に決まるもの

生成Artifactの内容digest(したがってAction key)、生成file一覧、manifestの内容、test結果は、生成するActionの完了までは不明でよい。これらは後続Actionへ渡す情報であり、拡張の入力にもなる。

## Freeze後の不変条件

確定済みの部分について、Actionの正常終了・異常終了・出力内容、および動的拡張のいずれによっても、次を変更・削除してはならない。

- targetの定義や対応付けられたProvider
- 確定済みのdependency edge
- Actionの入力や宣言された出力
- 確定済みのAction間の依存関係

許されるのは、[動的graph拡張](dynamic-graph.md)の規則に従う**追加**だけである。source / config由来のdiscoveryで、確定済み部分と無関係なtargetを追加・確定することも許される。

## Providerとの関係

Providerは、宣言済みのtarget、入力・出力、静的な値、および動的拡張で得た情報から構成する。拡張を経ずに、Action後のfile contentsを読んでProviderやtarget依存を再計算してはならない。

metadataの段階的な区別は[metadata](../model/metadata.md)で定義する。

## 未決事項

- 部分graphを確定・検証する具体的な粒度と、巨大graphで安全に早期実行開始する方法
- 部分的に確定したgraphを永続instantiation cacheとして再利用する境界
