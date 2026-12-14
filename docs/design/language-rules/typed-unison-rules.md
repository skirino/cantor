# typed rule の API 形

対応する spec: [Unison製 typed rule](../../spec/language-rules/typed-unison-rules.md)

満たす要件: 言語 rule を通常の library 関数として構成し、plan 構築で許される操作を `Build` 相当の ability に限定する。

以下は API の形を示す**概念的な Haskell 例**であり、確定した Unison の型や構文ではない。`Plan` は plan 構築の文脈を概念的に表す。

```haskell
pythonLibrary
  :: PythonLibrarySpec
  -> Plan (Target PythonLibraryInfo)

lib <- pythonLibrary spec

generated <- codeGenerator GeneratorSpec
  { inputSources = pythonSources (publicInfo lib)
  }
```

## Build ability

Unison 実装では、plan 構築を `Build` 相当の ability に限定し、その handler で graph への追加と memoization だけを許可する構成を試す。この制限は言語内の構造化であり、OS security sandbox ではない。
