# 外部 Python 環境の ArtifactTree

## 目的と scope

この spec は、外部 Python 環境を一つの ArtifactTree として構築し、後続 Action から利用する基本形を示す。環境に含まれる個々の file や、検証後に生成された manifest から build graph を変更しないことを要件とする。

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

取得後の個々の file に応じて target や graph edge を追加しない。検証や manifest 生成を Action として構成しても、それらの結果を環境生成 Action より前の target discovery や graph 構築へ戻さない。

実行時に得た manifest は、後続 Action の入力として使用できる。一方、manifest の内容から Provider を再計算したり、package target や dependency を追加したりする経路は作らない。環境全体を必要とする build / test では、その ArtifactTree を通常の Action input として扱う。

この構成は、出力 file 名が未知でも ArtifactTree と graph edge を事前に宣言できるという Artifact model の適用例であり、Action 出力による dynamic graph の例外ではない。
