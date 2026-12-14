# 外部 rule process と versioned JSON

## 目的と scope

この spec は、外部 process による target discovery と versioned JSON を使い、言語依存 adapter を介して共通表現へ接続する方式を定義する。言語非依存 core に個別 kind の schema を持ち込まず、外部 process による discovery と build Action 出力による動的 graph 変更を区別する。

## 外部 discovery の位置付け

外部 discovery は、version 付き JSON を返す[target discovery](../planning/target-discovery.md)の実装方式の一つである。入力と実行の制約、依存 closure の確定、Action 出力を graph へ戻さないという規則は同 spec を正本とする。

ここでは、外部 discovery から受け取った値をどう検証して共通表現へ接続するかを定義する。

## versioned JSON と kind schema の境界

以下は、protocol version 1 で一つの `python.library` target を返す JSON の正確な例である。

```json
{
  "protocol_version": 1,
  "targets": [
    {
      "label": "//app:lib",
      "kind": "python.library",
      "kind_version": 1,
      "attributes": {
        "sources": ["app/main.py", "app/util.py"],
        "dependencies": ["//core:lib"]
      }
    }
  ]
}
```

この境界では、二種類の version と schema を区別する。

- `protocol_version` は、envelope と target の共通 field を decode する protocol の version である。
- `kind` と `kind_version` は、`attributes` を解釈する言語別 schema を特定する。

上の例では、`python.library` version 1 の `attributes` に、string 配列の `sources` と、依存 label の string 配列の `dependencies` を含める。これは概念例としての schema であり、全ての kind が同じ属性を持つことを意味しない。core 側の `TargetSpec` では dependencies を依存解決用の共通表現として扱うため、adapter が kind 別 attributes 内の依存 label を検証・解決して正規化する。

## adapter の検証と core への正規化

JSON decoder / validator を含む言語依存 adapter が、次を検証する。

- protocol version と JSON の共通構造
- kind / kind version に対応する必須属性と各属性の型
- unknown field の有無
- 依存 label と label の重複

検証済みの内容だけを、core の `TargetSpec` / `ActionSpec` に正規化して渡す。core は kind 名から言語固有の `P` を推論せず、個別 schema の validator も持たない。共通表現の要素は[Target とその共通表現](../model/target.md)を参照する。

外部 JSON によって作った target と Unison製 typed rule の target は、core 上では同じ共通表現に接続する。ただし、実行時に得た `kind` 名だけから任意の型 `P` を持つ `Target<P>` を自動復元できるとは限らない。外部 JSON の検証済み attribute と、Unison の型付き公開情報の保証を同一視しない。

## 未決事項

- Unison製 typed rule と外部 JSON adapter に、それぞれどの機能を持たせるかは未決である。core / rule の論理境界は維持するが、process 化は必須にしない。
- 独立した rule library や外部 adapter の間での Provider 型互換性、必要な変換、error 表示は未決であり、実験で確認する。
