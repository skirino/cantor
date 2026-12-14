# Planning

## 目的とscope

この領域は、queryから必要なbuild定義やtargetを評価・発見し、今回のbuildに必要なgraphを得るまで(動的な拡張を含む)を定義する。

外部labelからbuild sourceを特定する具体的な規則は[build sources](../build-sources/spec.md)に、Actionをworkerへ割り当ててからの実行は[execution](../execution/spec.md)に属する。

## 基本原則

repository全体を評価した仮想的なgraphを事前にmaterializeする必要はない。graphは、queryに応じたlazyな評価・discoveryと、Action出力を入力にする[動的graph拡張](dynamic-graph.md)によって、確定済みの部分への追加として広がる。確定済みの部分は変更しない。

```text
query解決
  ↓
必要な定義のload / target instantiation / discovery
  ↓
部分graphの確定 / 検証
  ↓
Action実行 ⇄ 動的graph拡張(追加分を検証して確定)
```

詳細は[graph freezing](graph-freezing.md)と[動的graph拡張](dynamic-graph.md)に従う。

## Spec一覧

- [Query解決](query-resolution.md)
- [Lazy evaluation](lazy-evaluation.md)
- [Target discovery](target-discovery.md)
- [Graph freezing](graph-freezing.md)
- [動的graph拡張](dynamic-graph.md)
- [Graph検証とread-only query](graph-validation.md)
