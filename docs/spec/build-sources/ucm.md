# UCM と実行 runtime

## 目的と scope

この spec は、Unison source の parse / typecheck / compile に必要な frontend と、compile 済み program の実行に必要な runtime の責務を分ける。dynamic な Unison source load と、worker への既存の code transport を同一の仕組みとみなさないことも要件とする。

## モデル

Unison source の parse / typecheck / compile には UCM 相当の frontend が必要である。一方、compile 済み program の実行には UCM は不要である。開発・compile 環境(frontend)と、build tool / execution worker の実行 runtime(UCM なし)は分けて扱う。

実行形式と frontend 接続の具体的な方式は [design: UCM と実行 runtime の実現方式](../../design/build-sources/ucm-runtime.md) を参照する。

## 要件・制約

build tool / worker の実行を UCM や UCM codebase への暗黙のアクセスに依存させない。実行形式の選択肢は検証対象であり、確定した実行基盤とは扱わない。

query 時に必要な `BUILD.u` 等の source を選び、parse / typecheck / compile する処理は source frontend の責務である。これに対し、serialized root 値と参照される term / type の依存 closure を storage から取得し、worker が deserialize する処理は code transport の責務である。後者を利用しても、未処理の Unison source の package 解決や typecheck が自動的に行われるとは仮定しない。code transport の詳細は [definition loading](../distribution/definition-loading.md) に委ねる。

## 未決事項

source layout に応じて必要な package 依存だけを frontend へ渡す方式を、lazy load 要件とあわせて確認する必要がある。UCM なしで unknown definition の補填と deserialize をどこまで通常の Unison library で構成できるかは、code transport 側の重要な未検証前提であり、source frontend の結論から代用しない。
