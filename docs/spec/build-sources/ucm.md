# UCM と実行 runtime

## 目的と scope

この spec は、Unison source の parse / typecheck / compile に必要な frontend(UCM)と、compile 済み program の実行に必要な runtime の責務を分け、どの実行主体が UCM を必要とするかを定める。dynamic な Unison source load と、worker への既存の definition transport を同一の仕組みとみなさないことも要件とする。

## モデル

Unison source の parse / typecheck / compile には UCM 相当の frontend が必要である。この spec では、UCM を **source をコードにするコンパイラ**として位置付ける。Unison 製の build 定義(`BUILD.u` 相当、Unison 製 rule library)は、UCM が compile して[code bundle](#rule-codeの読み込みcode-bundle)にし、build tool が自身の process に読み込んで評価する。

| 実行主体 | UCM |
| --- | --- |
| build tool(Unison source の build 定義を compile する場合。code bundle の cache が無い、または source が変わった場合) | 必須。別 process のコンパイラとして使う |
| build tool(cache 済みの code bundle を評価する場合) | 不要 |
| build tool(外部 discovery の JSON だけで target を得る場合) | 不要 |
| execution worker | 不要 |
| compile 済み program の実行 | 不要 |

UCM は build tool の明示的な component であり、build tool は frontend へ明示的な interface(adapter)を通じて access する。評価のたびに UCM を起動したり、UCM の codebase に問い合わせたりはしない。

実行形式と frontend 接続の具体的な方式は [design: UCM と実行 runtime の実現方式](../../design/build-sources/ucm-runtime.md) を参照する。

## 要件・制約

- worker は UCM や UCM codebase へ暗黙に access してはならず、UCM なしで動作できなければならない。この制約は worker に対するものであり、build tool が frontend として UCM を使うことを禁じない。
- build tool が使う UCM の起動、project / codebase の準備、source の取り込みは build tool が管理し、利用者に UCM の操作や存在を意識させないことが望ましい。ただし利用者が UCM を直接使えること(rule library の開発、debug)は妨げない。この望ましさを理由に、frontend との明示的な境界を曖昧にしない。
- 必要な `BUILD.u` 等の source を選び、parse / typecheck / compile して code bundle にする処理は、source frontend(UCM)の責務である。これに対し、serialized root 値と参照される型定義の依存 closure を storage から取得し、worker が deserialize する処理は definition transport の責務である。後者を利用しても、未処理の Unison source の package 解決や typecheck が自動的に行われるとは仮定しない。definition transport の詳細は [definition loading](../distribution/definition-loading.md) に委ねる。
- 実行形式の選択肢は検証対象であり、確定した実行基盤とは扱わない。

## rule codeの読み込み(code bundle)

- UCM は、要求された target の定義と、それが依存する定義(rule library を含む)の closure を、**code bundle**にする。code bundle は、build tool が自身の process に読み込める、直列化された code である。
- build tool は、code bundle を自身の process に読み込み、その中で target を評価する。評価は、別の process には分けない。そのため、Provider の値は、型付きのまま、target の間で受け渡せる。
- code bundle の単位は、要求された target の定義の closure に限る。無関係な定義を含めない([lazy evaluation](../planning/lazy-evaluation.md))。
- code bundle は、定義の closure の hash と UCM の版を key として cache する([compile cache](../caching/compile-cache.md))。無関係な定義の変更では、無効にならない。
- code bundle を読み込むときは、期待する型を宣言する。実際の型と一致することを、**読み込む前に照合しなければならない**。型が一致しない場合は error とする。型の取り違えは、実行時に自動では検出されないためである。
- 読み込んだ code が実行できる操作は、型により、[`Build` ability](../language-rules/typed-unison-rules.md)に限られる。これは言語内の制約であり、OS sandbox ではない。
- worker は、code bundle を読み込まない。worker が受け取るのは、data だけである([definition loading](../distribution/definition-loading.md))。

具体的な形式、型の照合の方法は[design](../../design/build-sources/ucm-runtime.md)で決める。

## UCMの版

build toolが使うUCMの版は、cantor-buildの版に紐づけて固定する。版の違いで、同じ`BUILD.u`の評価結果が変わることを避けるためである。repositoryが記録する版は、[cantor-buildの版](settings.md#cantor-buildの版の固定)だけとし、利用者がUCMの版を別に管理する必要はない。

## 未決事項

- code bundle の起点(target ごとか、package ごとか)。source layout と lazy load の要件とあわせて決める。
- 数千個の定義を含む code bundle の、大きさ、読み込みの時間、メモリ。
- 主版をまたぐ、code bundle の互換性(同じ UCM の版の中では、cache の key が分かれるため、問題にならない)。
- UCM なしで unknown definition の補填と deserialize をどこまで通常の Unison library で構成できるかは、definition transport 側の未検証前提であり、source frontend の結論から代用しない。
