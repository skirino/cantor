# 外部 Python 環境の ArtifactTree

## 目的と scope

この spec は、外部 Python 環境を一つの ArtifactTree として構築し、後続 Action から利用する基本形を示す。環境全体を一つの ArtifactTree として扱う基本形を保ち、環境内の file や manifest から build graph を拡張する場合は動的 graph 拡張の規則に従うことを要件とする。

## モデル

外部 Python 環境は、`pyproject.toml + uv.lock + 固定 toolchain` から一括して作る例を基本形とする。

```text
環境生成 Action
  ↓
PythonEnvironment ArtifactTree
  ↓
検証・manifest 生成 Action
  ↓
後続 build / test Action への入力
```

`pyproject.toml`、`uv.lock`、固定 toolchain は環境生成 Action の入力とし、環境全体を `PythonEnvironment ArtifactTree` として宣言する。取得後の個々の file 名や内容を事前に確定する必要はない。

## 要件・制約

環境全体を必要とする build / test では、その ArtifactTree を通常の Action input として扱う。実行時に得た manifest は、後続 Action の入力として使用できる。

取得後の個々の file や manifest の内容から package target や dependency を追加する場合は、[動的 graph 拡張](../planning/dynamic-graph.md)として行う。拡張を経ずに、環境生成 Action の結果から Provider を再計算したり、target や dependency を追加したりしない。

この構成は、出力 file 名が未知でも ArtifactTree と graph edge を事前に宣言できるという Artifact model の適用例である。拡張を使う場合も、拡張点は事前に宣言する。
