# UCM と実行 runtime

## 目的と scope

この spec は、Unison source の parse / typecheck / compile に必要な frontend(UCM)と、compile 済み program の実行に必要な runtime の責務を分け、どの実行主体が UCM を必要とするかを定める。dynamic な Unison source load と、worker への既存の definition transport を同一の仕組みとみなさないことも要件とする。

## モデル

Unison source の parse / typecheck / compile には UCM 相当の frontend が必要である。この spec では、Unison 製の build 定義(`BUILD.u` 相当、Unison 製 rule library)を query 時に load して評価する経路では、**UCM が必須**とする。

| 実行主体 | UCM |
| --- | --- |
| build tool(Unison source の build 定義を load して評価する場合) | 必須。実行時 component として使う |
| build tool(外部 discovery の JSON だけで target を得る場合) | 不要 |
| execution worker | 不要 |
| compile 済み program の実行 | 不要 |

UCM は build tool の明示的な component であり、build tool は frontend へ明示的な interface(adapter)を通じて access する。

実行形式と frontend 接続の具体的な方式は [design: UCM と実行 runtime の実現方式](../../design/build-sources/ucm-runtime.md) を参照する。

## 要件・制約

- worker は UCM や UCM codebase へ暗黙に access してはならず、UCM なしで動作できなければならない。この制約は worker に対するものであり、build tool が frontend として UCM を使うことを禁じない。
- build tool が使う UCM の起動、project / codebase の準備、source の取り込みは build tool が管理し、利用者に UCM の操作や存在を意識させないことが望ましい。ただし利用者が UCM を直接使えること(rule library の開発、debug)は妨げない。この望ましさを理由に、frontend との明示的な境界を曖昧にしない。
- query 時に必要な `BUILD.u` 等の source を選び、parse / typecheck / compile する処理は source frontend の責務である。これに対し、serialized root 値と参照される型定義の依存 closure を storage から取得し、worker が deserialize する処理は definition transport の責務である。後者を利用しても、未処理の Unison source の package 解決や typecheck が自動的に行われるとは仮定しない。definition transport の詳細は [definition loading](../distribution/definition-loading.md) に委ねる。
- 実行形式の選択肢は検証対象であり、確定した実行基盤とは扱わない。

## UCMの版

build toolが使うUCMの版は、cantor-buildの版に紐づけて固定する。版の違いで、同じ`BUILD.u`の評価結果が変わることを避けるためである。repositoryが記録する版は、[cantor-buildの版](settings.md#cantor-buildの版の固定)だけとし、利用者がUCMの版を別に管理する必要はない。

## 未決事項

source layout に応じて必要な package 依存だけを frontend へ渡す方式を、lazy load 要件とあわせて確認する必要がある。UCM なしで unknown definition の補填と deserialize をどこまで通常の Unison library で構成できるかは、definition transport 側の重要な未検証前提であり、source frontend の結論から代用しない。
