# Bazel / Pantsに感じたpain points

この文書は、cantor-buildの設計動機を記録する背景資料であり、Bazel / Pantsとの完全な機能比較ではない。規約の正本は各[spec](../spec/planning/spec.md)とする。

中心となる不満は、「生成されたsource fileを一切利用できない」ことではない。**汎用Actionの生成物に必要なProviderを直接付けて、その公開情報を通常の値として後続のbuild定義へ渡しにくい**ことである。

## 汎用Actionと言語別Providerの間の段差

- Bazelの標準`genrule`では、生成物をfile群としてconsumerに渡せる一方、`PyInfo`のような言語別Providerを自由に構成して返すには、Action登録とProvider返却を行う独自Starlark ruleが必要になる。
- Pants 2.33の標準`shell_command`は出力を`FileSourceField`として生成する。Python sourceとして消費するには`experimental_wrap_as_python_sources`などを挟み、用途に合うwrapperがなければplugin側での対応が必要になる。
- その結果、「generatorは汎用Actionで十分なのに、言語ruleのconsumerに合わせるためだけに独自ruleやwrapperを追加する」というboilerplateが生じる。問題は処理の実行速度より、targetとProviderを構成するための抽象化・表現力である。

## Macro / build定義から参照できるmetadataの制限

- Bazelのmacroはtargetを宣言できるが、analysis後のdependencyのProviderを読めない。`native.existing_rule()`等は主に同一package内の宣言時attributeを読む仕組みであり、arbitraryな他packageの分析結果を通常の値として受け渡す仕組みではない。
- PantsのBUILD macroはtarget宣言のための軽量な仕組みで、複雑なmetadata処理はengineのtyped rules APIを使うplugin側に回す設計になっている。
- いずれも、build定義側で欲しいmetadataが見つかっても、そこから任意のActionや言語別Providerを同じ世界の関数として組み立てにくい。

## Rule作者とbuild記述者の世界の分離

Bazelはmacroとruleの双方をStarlarkで書けるが、loading / analysis / executionで利用できる情報と操作は分かれている。PantsでもBUILD macroとengine pluginは役割が異なる。

このため、言語ruleとcustom ruleの知識だけでなく、各systemのphase、field、Provider、intrinsic APIに合わせた拡張方法も必要になる。

今回の構想では、coreへ言語専用の特権機能を持ち込まず、言語依存処理を通常のrule libraryとして分離する。Unison製ruleではbuild定義と同じ言語の通常の関数として書き、外部processが適する場合には、同じcoreに接続するversioned JSON adapterとして扱う。

## Pain pointとしない点

- Bazelでは`py_library.srcs`がgenerated source filesを許容し、静的に指定できる生成fileを`genrule`から渡せる。
- Pants 2.33では`shell_command -> experimental_wrap_as_python_sources -> python_tests`による生成Python sourceのimportが動作することを確認した。
- したがって、課題は生成sourceの可否やfileの再生成ではなく、**任意のAction結果に言語別の意味を与え、必要な公開情報を直接構成・参照できるか**である。
- phase分離やrule APIの責務分割には依存追跡、incremental evaluation、並列化上の利点がある。この構想は、それらを全て否定するのではなく、`Target<P>`と、確定した部分graph(動的拡張で追加される)、query起点のlazy evaluationによって、別の形で両立させることを目指す。

参考:

- [Bazel rules](https://bazel.build/extending/rules)
- [Bazel native module](https://bazel.build/rules/lib/toplevel/native)
- [Pants macros](https://www.pantsbuild.org/stable/docs/writing-plugins/macros)
- [Pants `experimental_wrap_as_python_sources`](https://www.pantsbuild.org/stable/reference/targets/experimental_wrap_as_python_sources)
