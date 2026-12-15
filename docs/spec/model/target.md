# Target とその共通表現

## 目的と scope

この spec は、typed rule が扱う `Target<P>` と、engine core が扱う `TargetSpec` の関係を定義する。また、label、attributes、dependencies、target identity がそれぞれ何を表すかを明確にする。個別言語の attribute 意味や、Action の実行方式はここでは定めない。

## typed rule の `Target<P>`

Unison製の typed rule 層では、target を label と宣言時 attribute の集合だけでなく、`TargetId` と型付きの公開情報 `P` を持つ値 `Target<P>` として扱う。型の形の例は [design: Target の表現](../../design/model/target.md) を参照する。

`P` は、consumer が必要とする意味ある interface を表す。例えば source を表す Artifact、import paths、dependencies、compile / package artifacts、entry points が含まれうる。これらは生成方法ではなく利用方法に対応する情報なので、手書き source、generator、外部 package のいずれから生成された target でも、同じ型の公開情報を提供できる。

利用側は、label から repository を検索して公開情報の辞書を読むのではなく、rule 関数が返した `Target<P>` の値を使う。Provider の構成と汎用 Action への付与は、[汎用 Action と Provider](provider-and-action.md)で定義する。

## core の `TargetSpec`

engine core が依存解決と実行計画の構築に使う共通表現は、label、kind / kind version、attributes、dependencies、declared artifacts、actions を持つ。各要素の責務は次のとおり。

- `label` は target を指定し、依存を解決するための名前である。
- `kind` と `kind version` は、言語依存 adapter が attributes を解釈・検証する際の種別と version を示す。
- `attributes` は target の宣言内容を保持する。個別 kind の必須属性や型は core ではなく言語依存 adapter が検証する。
- `dependencies` は他 target への明示的な依存を表し、必要な依存 closure を解決する入力になる。
- 標準の公開情報(既定の出力、test情報)は、coreが解釈する公開情報である([標準の公開情報](#標準の公開情報))。
- `declared artifacts` と `actions` は、target に関連付けられた生成物の宣言と処理の記述を保持する。

core は `Target<P>` の `P` や `python.library` 等の言語固有 attributes の意味を解釈しない。typed rule と外部 rule adapter は、この `TargetSpec` / `ActionSpec` に正規化する。

## 標準の公開情報

engine coreは`P`を解釈しない。一方、`build` / `test`など、言語に依存しない操作のために、coreが解釈する**標準の公開情報**を、`P`とは別に持つ。標準の公開情報は`TargetSpec`の一部である。

- **既定の出力**: `build <target>`が作る出力([既定の出力](../execution/build-results.md))。
- **test情報**: そのtargetがtestであることと、testの実行に必要な情報([testの宣言](../execution/build-results.md#testの宣言))。

ruleは、言語固有の`P`と、標準の公開情報の両方を返す。標準の公開情報を持たないtargetも作れる。標準の公開情報の種類を増やす場合は、engine coreの変更を伴うため、必要性を確認した上で加える。

## 依存の制限(visibility)

初期は、依存の制限(Bazelの`visibility`のような、どのpackageのtargetが、そのtargetに依存してよいかを制限する仕組み)を持たない。どのtargetも、他の任意のtargetに依存できる。

後から追加できるよう、未決事項とする。追加する場合は、targetの宣言と依存解決の検証として加え、Actionの実行やcacheの規則は変えない。

## target identity と依存解決

`TargetId` は、instantiation・依存解決において「どの target か」を指す名前であり、label と configuration の組で識別される。初期は一つの build が単一の configuration(利用者の指定、無ければ既定)に限るため、実質的には label で識別される。build / test の対象は label から対象 target を解決し、宣言された dependencies をたどって `TargetId` を特定する。共有された dependency は同じ target として扱い、同一 build 内で評価を一度だけ行う(`TargetId` を単位に memoize できる)。

`TargetId` は評価結果や Action の identity ではない。Action の identity(Action Cache key)は[Action Cache の identity](../caching/action-cache-identity.md)に従い、入力や command の内容から決まる。動的 graph 拡張で追加された target も label で識別され、入力 Artifact の digest には依存しない。

label の重複や未定義 dependency は、通常の build Action を開始する前に検証する。本 spec は label の新しい文法や package 構造を追加しない。外部 JSON では依存を依存 label として表現し、adapter が検証して共通表現の依存へ解決する。

## 表現の境界

`Target<P>` と `TargetSpec` は同じ target の異なる側面を担うが、相互に自動変換できるとは限らない。特に、実行時に得た `kind` 名だけから任意の型 `P` を持つ `Target<P>` を復元する仕組みは前提にしない。

外部 rule から target を追加する際の JSON 表現と検証は、[外部 rule process と versioned JSON](../language-rules/external-rule-process.md)を参照する。metadata のうち plan 構築時に公開できる範囲は、[metadata の3段階](metadata.md)を参照する。
