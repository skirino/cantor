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

## Providerの型の宣言(未決)

外部JSONがProviderの型を宣言するfieldの名前と、型の名前の表し方は未決である。[外部JSONのtargetのProviderと依存](../../spec/language-rules/external-rule-process.md#外部jsonのtargetのproviderと依存)を参照する。

## discovery processの実行(未決)

[discoveryのtoolの入手と実行環境](../../spec/planning/target-discovery.md#discoveryのtoolの入手と実行環境)に対応する実現方式は未決である。discoveryのprocessを、Actionのworkerと同じ機構で動かすか、別のexecutorで動かすかを決める。macOS arm64のbuild toolからLinux x86_64向けにbuildする場合は、Linuxの実行環境が要る。
