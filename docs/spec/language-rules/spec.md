# 言語 rule と core の境界

## 目的と scope

この領域では、言語非依存 engine core と言語依存 rule / adapter の責務を分けつつ、二つの rule 実装方式を共通表現へ接続する方法を定義する。論理的な責務境界と、別 process にするかどうかの物理的な境界は別に扱う。

## 論理境界と process 境界

言語非依存 core と言語依存 rule の分離は必須だが、言語依存処理を必ず別 process にすることは求めない。

言語非依存 core の責務:

- label / DAG / dependency 解決
- Artifact / Action の共通表現
- graph 評価 / cache / scheduling
- Action 出力を入力にする[動的 graph 拡張](../planning/dynamic-graph.md)の評価(拡張の入力と結果の検証は core が行い、拡張で target を作る関数は rule が与える)
- 標準の公開情報(既定の出力、test 情報)の解釈([標準の公開情報](../model/target.md#標準の公開情報))
- object storage / broker protocol
- local / remote execution

言語依存 rule / adapter の責務:

- `PythonLibraryInfo` 等の固有の型
- 固有 attributes の意味と検証
- source / import / package metadata の解析
- target discovery の規則
- 言語固有の Action への変換
- 標準の公開情報(既定の出力、test 情報)の構成
- compiler 出力や生成物の解釈

core が `python.library` 等の固有 attributes を直接解釈することは避ける。Target と共通表現の語彙は[build model](../model/spec.md)を参照する。

## 共通 IR への接続

```text
Unison製 typed rule ──┐
                      ├─→ 共通 TargetSpec / ActionSpec ─→ engine core
外部 process + JSON ──┘
```

Unison製 typed rule は `Target<PythonLibraryInfo>` 等の型付き API を保ちながら、core 向けの共通表現を作る。外部 process + JSON では、言語依存 adapter が JSON の decode / 検証を行い、検証済みの `TargetSpec` / `ActionSpec` へ正規化する。

外部 process + JSON には、実行時 schema 検証と versioned protocol が必要である。この protocol は外部 plugin 的な境界のために必要なものであり、Unison だけで rule を実装する場合にも必須ということではない。どちらを選んでも core の共通表現と責務を変えない。

## 小 spec

- [Unison製 typed rule](typed-unison-rules.md): `Target<P>` を返す通常の library 関数と、plan 構築を制限する `Build` 相当 ability の責務を示す。
- [外部 rule process と versioned JSON](external-rule-process.md): 外部 discovery の JSON 境界、kind 別 schema の検証、core への正規化を示す。
