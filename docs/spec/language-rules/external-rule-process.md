# 外部 rule process と versioned JSON

## 目的と scope

この spec は、外部 process による target discovery と versioned JSON を使い、言語依存 adapter を介して共通表現へ接続する方式を定義する。言語非依存 core に個別 kind の schema を持ち込まず、外部 process による discovery と、build Action 出力を入力にする[動的 graph 拡張](../planning/dynamic-graph.md)を区別する。

## 外部 discovery の位置付け

外部 discovery は、version 付き JSON を返す[target discovery](../planning/target-discovery.md)の実装方式の一つである。入力と実行の制約、依存 closure の確定に関する規則は同 spec を正本とする。Action 出力を使う拡張は動的 graph 拡張の規則に従う。

ここでは、外部 discovery から受け取った値をどう検証して共通表現へ接続するかを定義する。

## versioned JSON と kind schema の境界

外部 JSON では、二種類の version と schema を区別する。

- `protocol_version` は、envelope と target の共通 field を decode する protocol の version である。
- `kind` と `kind_version` は、`attributes` を解釈する言語別 schema を特定する。

core 側の `TargetSpec` では dependencies を依存解決用の共通表現として扱うため、adapter が kind 別 attributes 内の依存 label を検証・解決して正規化する。JSON の具体例は [design: 外部 rule の JSON 例](../../design/language-rules/external-rule-process.md) を参照する。

## adapter の検証と core への正規化

JSON decoder / validator を含む言語依存 adapter が、次を検証する。

- protocol version と JSON の共通構造
- kind / kind version に対応する必須属性と各属性の型
- unknown field の有無
- 依存 label と label の重複

検証済みの内容だけを、core の `TargetSpec` / `ActionSpec` に正規化して渡す。core は kind 名から言語固有の `P` を推論せず、個別 schema の validator も持たない。共通表現の要素は[Target とその共通表現](../model/target.md)を参照する。

外部 JSON によって作った target と Unison製 typed rule の target は、core 上では同じ共通表現に接続する。ただし、実行時に得た `kind` 名だけから任意の型 `P` を持つ `Target<P>` を自動復元できるとは限らない。外部 JSON の検証済み attribute と、Unison の型付き公開情報の保証を同一視しない。

## 外部JSONのtargetのProviderと依存

外部discoveryや外部JSONが返したtargetも、[Provider](../model/provider-and-action.md)を持てる。Unison製のtyped ruleが、外部由来のtargetに依存して、その公開情報を型付きで読めるようにするためである。

- JSONは、そのtargetが公開するProviderの**型**を宣言する。宣言できるのは、typed ruleが理解する既知の型(例: `PythonLibraryInfo`)に限る。型の名前の表し方は[design](../../design/language-rules/external-rule-process.md)で決める。
- 言語依存adapterが、宣言された型に対してJSONの内容を検証し、型付きのProviderの値に変換する。変換できない、または未知の型を宣言した場合は、errorとする。
- Providerの型は静的に決まる。[動的graph拡張](../planning/dynamic-graph.md)の規則と同じである。
- 変換できたtargetは、typed ruleのtargetと同じ`Target<P>`として、他のtyped ruleから使える。
- Providerを宣言しないtargetは、engine coreの`TargetSpec`としてだけ使える。typed ruleは、そのProviderを読めない。依存関係を張るだけの利用は妨げない。

## 未決事項

- Unison製 typed rule と外部 JSON adapter に、それぞれどの機能を持たせるかは未決である。core / rule の論理境界は維持するが、process 化は必須にしない。
- 独立した rule library や外部 adapter の間での Provider 型互換性、必要な変換、error 表示は未決であり、実験で確認する。
