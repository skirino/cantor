# Unison製 typed rule

## 目的と scope

この spec は、Unison製の言語 rule を通常の library 関数として構成し、型付きの公開情報を扱う方式を定義する。また、plan 構築で許可する操作を `Build` 相当の ability に限定する原則と、その制限の適用範囲を示す。

## `Target<P>` を返す通常の library

typed rule は、言語固有の入力から `Target<P>` を構成する通常の関数である。以下は API の形を示す**概念的な Haskell 例**であり、確定した Unison の型や構文ではない。

```haskell
pythonLibrary
  :: PythonLibrarySpec
  -> Plan (Target PythonLibraryInfo)
```

consumer は label から repository 内の target を検索するのではなく、関数が返した `Target<P>` の値を直接使う。

```haskell
lib <- pythonLibrary spec

generated <- codeGenerator GeneratorSpec
  { inputSources = pythonSources (publicInfo lib)
  }
```

`PythonLibraryInfo` 等の `P` は言語依存 rule の内部表現であり、core にはそのまま持ち込まない。rule は core 向けに `TargetSpec` / `ActionSpec` を構成する。`Target<P>` と `TargetSpec` の責務は[Target とその共通表現](../model/target.md)を参照する。

言語専用 rule も汎用 Action に Provider を付ける処理も、engine の特別な機能ではなく通常の library 関数として定義する。Provider の構成に使える情報は[汎用 Action と Provider](../model/provider-and-action.md)に従う。

## plan 構築を限定する `Build` 相当 ability

Unison実装では、plan 構築を `Build` 相当の ability に限定し、その handler で graph への追加と memoization だけを許可する構成を試す。上の Haskell 例の `Plan` は、この plan 構築の文脈を概念的に表す。

build 定義と typed rule には次を求める。

- 必要な target と依存を宣言し、共通表現を構成する。
- `IO` や raw subprocess を plan 作者へ直接公開しない。
- build 定義や言語 rule から通常の build Action を直接起動しない。
- 外部実行が必要な処理は Action として宣言し、実行は engine へ委ねる。
- target discovery のための外部 process は通常の build Action とは別に扱う。

外部 discovery の反復や Action 出力の扱いを変更するものではなく、純粋な plan 構築と engine による外部実行を分けるための制約である。

## 言語内の制限と OS sandbox の違い

`Build` ability による制限は、Unison のコード内で plan 構築を構造化するためのものであり、**OS security sandbox ではない**。ability を公開範囲の設計に使うことと、process の filesystem、network、実行権限を保護することを混同しない。実行時の hermeticity や worker の信頼境界は、この ability だけでは保証されない。
