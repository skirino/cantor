# Artifact と ArtifactTree

## 目的と scope

この領域は、source、生成file、directory、外部環境をbuild planとActionの入出力として表す規則を定義する。

## 共通原則

Artifact / ArtifactTree は、内容や個々の生成file名が実行前に不明でも、build plan上で参照できる入出力の単位である。宣言されたArtifactを後続Actionへ渡せる。また、生成されたArtifactの内容は、[動的graph拡張](../planning/dynamic-graph.md)を経てtarget / graph edge / Providerの追加に使える([metadataの区分](../model/metadata.md)も参照)。

言語別sourceとしての解釈と、Artifactの保存・digest計算は分ける。後者は[storage](../storage/spec.md)の責務である。

## 子 spec

- [ArtifactTreeによる入出力](artifact-tree.md): file名が未確定の生成物とdirectoryの宣言、言語別sourceとの境界。
- [外部Python環境のArtifactTree](external-dependencies.md): lockfileと固定toolchainから環境を作る具体例。
- [pathとlabelの規則](paths.md): 大文字・小文字とUnicodeの扱い。
- [sourceのArtifact化とsource snapshot](source-artifacts.md): どのsource fileがArtifactになるか、build中の一貫性。
- [Actionの分割粒度](action-granularity.md): cache /再実行とremote overheadのtradeoff。
