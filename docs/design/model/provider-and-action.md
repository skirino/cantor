# 汎用 Action と Provider の API 形

対応する spec: [汎用 Action と Provider](../../spec/model/provider-and-action.md)

満たす要件: 言語 rule と build 定義を通常の関数で構成し、特定言語専用の wrapper を core の特別な機能にしない。

以下は API の形を示す**概念的な Haskell 例**であり、確定した Unison の型や構文ではない。

```haskell
runAction
  :: ActionSpec
  -> ProviderSpec p
  -> Plan (Target p)
```

`ActionSpec` は、command、入力 Artifact、宣言された出力、environment、cwd、platform、cache 方針を持つ。`ProviderSpec p` は、宣言済みの入力・出力・静的な値から `p` を構成する。

```haskell
pythonLibrary
  :: PythonLibrarySpec
  -> Plan (Target PythonLibraryInfo)
```

利用側は返された値を直接組み合わせる。

```haskell
lib <- pythonLibrary spec

generated <- codeGenerator GeneratorSpec
  { inputSources = pythonSources (publicInfo lib)
  }
```

`pythonSources (publicInfo lib)` は公開情報の参照であり、Action input への追加ではない。
