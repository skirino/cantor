# Lazy evaluation

## 目的とscope

build / testの初期化コストを、repository全体ではなく、要求targetの依存closureと必要な設定・rule libraryに比例させるための要件を定義する。

lazy evaluationとは、必要な処理を後回しにすることであり、無関係な処理を特殊な順序で全て実行することではない。

## 評価コストの原則

概念的には次の形を目指す。

```text
Cost(build target)
  = repo共通設定の必要な処理
  + 必要なpackage discovery
  + 依存closure内の未cache moduleのcompile
  + 依存closure内の必要なtarget instantiation
  + 必要なActionの実行
```

次の形を通常のbuild条件にしてはならない。

```text
Cost(build target)
  = repository内の全BUILDのcompile / link / 評価
  + 必要なActionの実行
```

cacheとprocess起動のcostがあるため、これは実時間の厳密な等式ではない。必要な処理の対象範囲を表す。

## Targetの選択的なinstantiation

無関係なtargetを含む全target listをstrictに構築して、最後に選択するAPIを中心にしてはならない。全targetを生成・収集してから評価する構造では、この要件を満たせないため、中心APIをquery起点のtarget instantiationにする。

Unisonはstrict評価が基本であり、明示的なthunkで遅延する。したがって、target function / definitionを必要時にだけ評価し、その結果を保存する経路を明示する。言語全体のlazy評価を前提にしない。

対象targetだけでなく、対象packageに含まれる別targetまでどこまでparse / typecheck / evaluateするかは区別する。Unison製build定義の場合、source fileの取り込み粒度とdefinition評価粒度は同じではない。

## Memoization

同一build / configuration内で同じtarget IDのinstantiationを繰り返さない。同じtargetが複数の依存から参照された場合も、論理的なinstantiationは一度にする。

discoveryについても、対象packageとdiscovery key等を単位としてmemoizeする。複数のquery targetが同じdiscovery結果を必要とする場合、単純に同一processを繰り返さないようにする。ただし、target IDだけで永続cacheを共有する設計にはしない。長期cacheの入力は[instantiation cache](../caching/instantiation-cache.md)で定義する。

## 制限

- 全targetを集めたglobal registryを必須入力にしない。
- 通常のbuildからrepository全体の自由検索を行わない。
- 評価途中の他targetの結果を無制限に読むmacroを提供しない。
- repo共通設定への全変更が全packageの無条件再compileを招く構造に依存しない。
- 単一の巨大build executableを毎回compile / linkすることを実行の前提にしない。

## 未決事項

- code bundleの起点の粒度(targetごとか、packageごとか)([UCM](../build-sources/ucm.md))
- 長寿命evaluatorのprocess形態と、短命CLIから使う場合のcache共有
- repo共通設定、rule library、package定義のcache keyと更新範囲
