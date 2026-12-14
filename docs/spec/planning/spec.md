# Planning

## 目的とscope

この領域は、queryから必要なbuild定義やtargetを評価・発見し、今回のbuildに必要な静的graphを得るまでを定義する。

外部labelからbuild sourceを特定する具体的な規則は[build sources](../build-sources/spec.md)に、Actionをworkerへ割り当ててからの実行は[execution](../execution/spec.md)に属する。

## 基本原則

repository全体を評価した仮想的なgraphを事前にmaterializeする必要はない。一方、Action出力によってgraphを書き換えるdynamic graphも採用しない。queryに応じたlazyな処理と、Actionから独立したgraph確定を分けて考える。

```text
初期実装の進行:

query解決
  ↓
必要な定義のload / target評価 / discovery
  ↓
依存closureのgraph確定
  ↓
graph検証
  ↓
Action実行
```

将来のpipelineでは、各Actionについて必要部分graphの確定・検証後に開始できる。確定済み部分以外の評価 / discoveryとAction実行を重ねても、ActionResultからgraphを再構成しない。詳細は[graph freezing](graph-freezing.md)に従う。

## Spec一覧

- [Query解決](query-resolution.md)
- [Lazy evaluation](lazy-evaluation.md)
- [Target discovery](target-discovery.md)
- [Graph freezing](graph-freezing.md)
- [Graph検証とread-only query](graph-validation.md)
