# Target の表現

対応する spec: [Target とその共通表現](../../spec/model/target.md)

満たす要件: typed rule は型付きの公開情報を持つ `Target<P>` を扱い、core は `P` を解釈しない共通表現 `TargetSpec` を扱う。

以下は型の形を説明する**概念的な Haskell 表記**であり、確定した Unison API ではない。

```haskell
data Target p = Target
  { targetId   :: TargetId
  , publicInfo :: p
  }
```

core の `TargetSpec` の構成要素:

```text
TargetSpec
  label
  kind / kind version
  attributes
  dependencies
  declared artifacts
  actions
```

未決: `TargetSpec` に `TargetId` を持たせるか、それとも label と configuration から導出するか。spec では `TargetId = label + configuration` で、結果の identity とは別とする。
