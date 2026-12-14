# Graph検証とread-only query

## 目的とscope

確定したgraphに対する検証と、graph情報を活用するqueryの扱いを定義する。

targetを新たに追加するdiscoveryは[graph freezing](graph-freezing.md)の前に終わっている。ここで扱う検査は、build graphを書き換える処理ではない。

## 検証対象

通常のbuildでは、初期実装において今回materializeした依存closureを検証する。将来の部分graph単位の実行では、開始するActionに必要な確定済み部分を検証する。必要に応じて、次を検査する。

- 未定義の依存targetがないこと
- 同じlabelを複数targetが衝突なく占有していること
- 依存関係にcycleがないこと
- 複数Actionが矛盾する出力を宣言していないこと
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

これらのqueryは新しいActionをgraphへ追加せず、Providerを再計算しない。対象範囲を広げる場合は、その範囲のsource / definition / discoveryを明示的に評価して別のgraphを得る。

## Failure semantics

必要なgraphの検証に失敗した状態で通常Actionを開始してはならない。errorには、該当targetと、可能であればその生成元となったpackage / definition / discovery recipeを含める。

後続buildで無関係なtargetの定義が変化した場合に、このquery結果をどこまで再利用できるかは[evaluation cache](../caching/evaluation-cache.md)の課題とする。
