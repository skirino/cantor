# 外部 rule の JSON 例

対応する spec: [外部 rule process と versioned JSON](../../spec/language-rules/external-rule-process.md)

protocol version 1 で一つの `python.library` target を返す例。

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

`python.library` version 1 の `attributes` は、string 配列の `sources` と、依存 label の string 配列の `dependencies` を含む。これは概念例としての schema であり、全ての kind が同じ属性を持つことを意味しない。

未整理: `sources` を file path の文字列とするか、Artifact 参照とするか。
