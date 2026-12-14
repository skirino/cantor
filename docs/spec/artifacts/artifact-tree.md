# ArtifactTreeによる入出力

## 目的と scope

この spec は、Action の入力・出力を表す Artifact / ArtifactTree と、file 名が実行前には分からない出力の扱いを定める。

## ArtifactTree

Artifact は、Action の入力・出力となる file または file 群への参照である。directory 全体を一つの ArtifactTree として扱えるようにし、出力 file 名が実行前には分からない generator や package 展開を、個々の file path を全て事前列挙せずに宣言する。

出力内容や内容 digest が実行前には分からないこと自体は問題ではない。出力 path / ArtifactTree、target、graph edge を事前に宣言し、通常 Action 開始前に対象 graph を確定する。

言語固有の source 型も必ずしも静的な file list に限定しない。「この ArtifactTree を Python source として扱う」のような意味を持たせ、手書き source、generator、外部 package の生成物を言語 rule から利用できるようにする。

## source / Artifactの読み取り規約

graph 確定前の target discovery で読む source / config と、通常 Action の入力・出力となる Artifact を区別する。前者は[target discovery](../planning/target-discovery.md)の入力であり、Actionの生成Artifactは後続Actionの入力として渡す。

Action を実行しなければ分からない生成 file 一覧、manifest の内容、生成物の内容、test 結果は Artifact として扱う。それらを[targetやProviderの構築へ戻さない](../model/metadata.md)。metadataの参照とArtifactの実行依存の違いは[汎用ActionとProvider](../model/provider-and-action.md)に従う。

ArtifactTree を言語別 source として検証する場合も、通常 Action が出力した検証結果を graph 構築へ戻さない。

## 適用例

外部Python環境への適用例は[外部Python環境のArtifactTree](external-dependencies.md)に記す。

## 未決事項

ArtifactTree から言語別 source を解釈する検証規約は未決である。具体的な source 型への対応と検証方法を定める場合も、通常 Action の検証結果を graph 構築へ戻さない境界は維持する。
