# Graph検証とread-only query

## 目的とscope

確定したgraphに対する検証と、graph情報を活用するqueryの扱いを定義する。

targetを新たに追加するdiscoveryと[動的graph拡張](dynamic-graph.md)は、それぞれの追加分が検証を通ってから確定する。ここで扱う検査は、確定済みのbuild graphを書き換える処理ではない。

## 検証対象

開始するActionに必要な確定済み部分と、discovery / 動的拡張で追加された部分を検証する。依存closure全体を確定してから実行する実装では、そのclosure全体を検証する。必要に応じて、次を検査する。

- 未定義の依存targetがないこと
- 同じlabelを複数targetが衝突なく占有していること
- 依存関係にcycleがないこと
- 複数Actionが矛盾する出力を宣言していないこと(同じpathに異なるArtifactを置く場合を含む。[sandbox内のpath](../execution/action-semantics.md#sandbox内の入力と出力のpath))
- 言語依存adapterの検証を通過した共通表現になっていること

repository全体のunused targetやcycle、graph-wide集計は、明示的な全域queryとして扱う。通常のsingle target buildのために全域を暗黙に評価しない。

全targetを毎回列挙しなくても出力衝突を管理できるよう、label / package由来のoutput namespaceやcontent-addressed artifactを利用する。ただし、content addressingという性質だけでtarget labelの一意性を保証されたものとはみなさない。

## Read-only query

graphが確定した後の検査・集計は、原則としてread-onlyにする。

例:

- 依存関係の表示
- graph-wideな統計
- 出力の重複の検査
- cycleの検出
- unused targetの検査

これらのqueryは新しいActionをgraphへ追加せず、Providerを再計算しない。buildのActionも実行しない。ただし、discoveryに必要なtoolの[入手](target-discovery.md#discoveryのtoolの入手と実行環境)は、graphを変えないため、行ってよい。対象範囲を広げる場合は、その範囲のsource / definition / discoveryを明示的に評価して別のgraphを得る。

### 動的拡張とquery

read-only queryはActionを実行しない。したがって、[動的graph拡張](dynamic-graph.md)のgenerator Actionも実行せず、拡張の評価もしない。

- 拡張点を含むtargetは、拡張前の状態で扱う。拡張で追加されるtarget / edge / Providerは、queryの結果に含まれない。
- 拡張が未評価のため結果が部分的になりうる場合、queryの出力でそれを明示する。たとえば、どのtargetが未展開の拡張点を持つかを示す。cycleやunused targetなどの「無い」ことを示す結果は、拡張前のgraphについてのものである。
- 拡張が既に確定済み(結果が利用可能)の場合にそれをqueryへ反映するかは、設計で決める。反映する場合も、queryのためにgenerator Actionを新たに実行しない。

拡張後のgraphを対象に検査したい場合は、通常のbuildで拡張を確定させる。

## Failure semantics

必要なgraphの検証に失敗した状態で通常Actionを開始してはならない。errorには、該当targetと、可能であればその生成元となったpackage / definition / discovery recipeを含める。

後続buildで無関係なtargetの定義が変化した場合に、このquery結果をどこまで再利用できるかは[instantiation cache](../caching/instantiation-cache.md)の課題とする。
