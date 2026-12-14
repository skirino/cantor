# 汎用 Action と Provider

## 目的と scope

この spec は、汎用 Action の生成物に型付きの公開情報を関連付け、言語 rule と build 定義を通常の関数で構成する原則を定義する。特定言語専用の wrapper を core の特別な機能にはしない。Action の lifecycle や executor の実装は扱わない。

## 通常の関数による構成

汎用 Action が file list だけを返せるという制約は設けない。以下は API の形を示す**概念的な Haskell 例**であり、確定した Unison の型や構文ではない。

```haskell
runAction
  :: ActionSpec
  -> ProviderSpec p
  -> Plan (Target p)
```

`ActionSpec` は、command、入力 Artifact、宣言された出力、environment、cwd、platform、cache 方針を持つ。`ProviderSpec p` は、宣言済みの入力・出力・静的な値から `p` を構成し、その結果を `Target<P>` の公開情報とする。

言語 rule も同じく通常の関数として表す。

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

この例での `pythonSources (publicInfo lib)` は公開情報の参照である。言語専用の wrapper が必要になった場合も、それは engine の特別な機能ではなく、通常の library 関数として定義する。

## Provider を構成できる情報

Provider は plan 構築時に確定する情報から作る。宣言済みの Artifact や静的な値を含められる一方、Action の実行後に得られる file contents や生成 file 一覧を読んで Provider を決めることはできない。

これにより、異なる生成経路の target が同じ `PythonLibraryInfo` 等を公開できる。consumer は、生成経路ではなく公開された interface に依存する。plan 構築時の情報と Action 実行時の情報の区別は、[metadata の3段階](metadata.md)に従う。

## metadata の参照と実行依存の違い

`Target<P>` の公開情報を plan 構築のために参照することと、その target の全 Artifact を Action input にすることは別である。前者だけでは、公開 target の全生成物に対する実行時依存を意味しない。Artifact を実際に command input に加えた時点で、その Artifact を生成する Action との実行時依存が生じる。

したがって、公開情報に Artifact への参照を含めること自体と、その Artifact を使用する処理を宣言することを混同しない。

## 未決事項

- 別々の rule library 間で `Target<P>` / Provider を受け渡す際の Unison の型互換性、変換、error 表示は実験で確認する。同名・同形に見える型でも、definition hash の違いによって自動的に互換になるとは限らない。
- Provider の公開範囲を、consumer の必要に応じてどこまで狭めるかは未決である。
