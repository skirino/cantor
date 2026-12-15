# metadata の3段階

## 目的と scope

この spec は、build に関わる metadata を、いつ確定し、どこで利用できるかによって3段階に分類する。特に、plan 構築と graph query に使える情報と、Action の実行結果としてしか得られない情報を混同しない。

## A. plan 構築時に確定する公開情報

target の instantiation と依存解決の過程で確定し、`Target<P>` の公開情報として必要時に参照できる。

概念例:

- source を表す Artifact
- public headers
- import paths
- 宣言された output paths
- dependencies

これらは Action の実行内容を読まなくても決まる宣言・参照である。engine core が解釈する[標準の公開情報](target.md#標準の公開情報)(既定の出力、test 情報)も、この段階で確定する。公開情報の構成方法は[汎用 Action と Provider](provider-and-action.md)を参照する。

## B. graph の検査や集計で得られる情報

今回必要な graph IR が確定した後の **read-only query** として扱う。

概念例:

- graph-wide な依存関係
- unused target
- 出力の重複
- cycle
- 統計

query は graph を変更せず、Action も実行しない。動的拡張の generator Action も実行しないため、拡張点は未展開のまま扱い、結果が部分的になる場合はそれを明示する([Graph検証とread-only query](../planning/graph-validation.md))。結果を target discovery、動的拡張、Provider 構成へ戻さない。repository 全体の集計を要求した場合は、その query の対象範囲を load / 評価する。全 repository の評価を通常の target build に必須化するという意味ではない。

## C. Action を実行しなければ分からない情報

Action を実行した結果としてだけ得られ、Artifact または実行結果として後続 Action へ渡す。

概念例:

- 生成された file 一覧
- manifest の内容
- 生成物自体の内容
- テスト結果

この段階の情報のうち、Artifact の内容は[動的 graph 拡張](../planning/dynamic-graph.md)の入力にでき、拡張を経て target、graph edge、Provider の追加に使える。拡張を経ずに、これらを target の追加、graph edge の変更、Provider の再計算に使用しない。出力内容や内容 digest が実行前には分からないこと自体は問題ないが、出力 path / ArtifactTree と、拡張点となる依存は事前に宣言する。exit status、stdout / stderr、test 結果は拡張の入力にしない。

## 他の情報との境界

metadata を plan 構築のためだけに参照することと、Artifact を command input に加えて実行依存にすることの違いは、[汎用 Action と Provider](provider-and-action.md)を正本とする。
