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

## discoveryと動的graph拡張の分担

graphにtargetやedgeを追加する経路は、二つある。どちらも残し、入力で使い分ける。

- **discovery**: source / configだけから決まる情報を、Actionを実行する前に得る。
- **動的graph拡張**: Actionの出力に依存する情報を、そのActionの完了後に得る。

| | discovery | 動的graph拡張 |
| --- | --- | --- |
| 入力 | source / config(Action出力は使わない) | 確定したArtifactの内容(基本はJSON) |
| 評価する時点 | Actionの実行前 | 入力のArtifactを作るActionの完了後 |
| 実行の形 | plan側の処理。Unison製ruleまたは外部process | plan側の処理(Build abilityの範囲)。Actionではない |
| read-only queryへの反映 | する | しない(拡張前のgraphとして扱う) |
| 読めるfile | source snapshotの範囲。読んだものを読み取り集合として記録する | 宣言したArtifactだけ |
| 連鎖 | 反復の範囲と終了検出は未決 | しない(既存のtargetにだけ付ける) |
| cache | [discovery cache](../caching/discovery-cache.md) | [instantiation cache](../caching/instantiation-cache.md) |

使い分けの規則:

- 結果がsource / configだけで決まり、queryからも見えてほしい情報(import解析による依存、lockfileからのtarget、package規則によるtarget)は、discoveryで得る。graphはActionの実行前に確定・検証できる。
- 結果がAction出力に依存する情報(generatorが作るtarget、生成物の内容による依存)は、動的graph拡張で得る。
- source / configだけで決まる情報を、解析Actionと動的graph拡張で得ることも妨げない。ただし、その結果はread-only queryに反映されず、解析Actionの完了まで確定しない。
- discoveryはAction出力を入力にしない。Action出力を使う処理を、discoveryとして扱わない。

詳細は[Target discovery](target-discovery.md)と[動的graph拡張](dynamic-graph.md)に従う。

## Spec一覧

- [Query解決](query-resolution.md)
- [Lazy evaluation](lazy-evaluation.md)
- [Target discovery](target-discovery.md)
- [Graph freezing](graph-freezing.md)
- [動的graph拡張](dynamic-graph.md)
- [Graph検証とread-only query](graph-validation.md)
