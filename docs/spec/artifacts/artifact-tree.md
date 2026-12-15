# ArtifactTreeによる入出力

## 目的と scope

この spec は、Action の入力・出力を表す Artifact / ArtifactTree と、file 名が実行前には分からない出力の扱いを定める。

## ArtifactTree

Artifact は、Action の入力・出力となる file または file 群への参照である。directory 全体を一つの ArtifactTree として扱えるようにし、出力 file 名が実行前には分からない generator や package 展開を、個々の file path を全て事前列挙せずに宣言する。

出力内容や内容 digest が実行前には分からないこと自体は問題ではない。出力 path / ArtifactTree と、その内容を使って graph を拡張する場合の拡張点は事前に宣言する。生成物の内容から target、graph edge、Provider を得る手順は[動的 graph 拡張](../planning/dynamic-graph.md)に従う。

言語固有の source 型も必ずしも静的な file list に限定しない。「この ArtifactTree を Python source として扱う」のような意味を持たせ、手書き source、generator、外部 package の生成物を言語 rule から利用できるようにする。

## ArtifactTreeの部分path

ArtifactTreeの中の特定のpath(fileまたは部分directory)を、Artifactとして参照できる。

- 部分pathは、tree全体のArtifactと、treeの中のpathの組で表す。Actionの入力にも、Providerに含めるArtifactの参照にも使える。
- Actionの実行時に、部分pathの内容だけをdigestに解決する。[Action key](../caching/action-cache-identity.md)には、tree全体のdigestではなく、その部分pathのdigestが入る。treeの中の無関係なfileが変わっても、部分pathを入力にするActionのkeyは変わらない。
- 部分pathを指す時点では、その存在は確認できない場合がある(treeを作るActionが未完了、あるいはtreeの内容が事前に分からない)。tree確定後に、指したpathが存在しなければ、その部分pathを入力にするActionは失敗とし、cacheしない。
- 部分pathの参照は、tree全体の生成Actionへの実行時依存を持つ。tree全体を入力にする場合と同じである。

## source / Artifactの読み取り規約

source / config を入力にする[target discovery](../planning/target-discovery.md)と、Action の生成 Artifact を区別する。生成 Artifact は後続 Action の入力として渡せる。また、その内容(生成 file 一覧、manifest の内容、生成物の内容)は[動的 graph 拡張](../planning/dynamic-graph.md)の入力として、target や Provider の構築に使える。拡張を経ずに graph へ戻すことはしない。metadata の参照と Artifact の実行依存の違いは[汎用 Action と Provider](../model/provider-and-action.md)に従う。

ArtifactTree を言語別 source として検証・解析した結果も、動的 graph 拡張の規則に従って graph に反映する。

## 適用例

外部Python環境への適用例は[外部Python環境のArtifactTree](external-dependencies.md)に記す。

## 未決事項

ArtifactTree から言語別 source を解釈する検証規約(import 解析を含む)は未決である。具体的な source 型への対応と検証方法を定める場合も、graph への反映は動的 graph 拡張の不変条件に従う。
