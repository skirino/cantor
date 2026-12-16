# runtime compatibility: compile / runtime / Provider 型

## 目的と scope

Unison source の compile 環境と、UCM なしで動作する worker の実行環境を区別し、value / 定義の transport に必要な互換性情報を整理する。独立した rule library 間の Provider 型互換性と、runtime 性能の検証項目もここにまとめる。

`BUILD.u` 相当の lazy load、UCM frontend、compile cache の詳細は [build sources / UCM](../build-sources/ucm.md) を正本とする。

## compileとruntimeの分離

Unison sourceのparse / typecheck / compileにはUCM相当のfrontendが必要だが、compile済みprogramの実行にUCMは不要である(Unison製build定義は、UCMがcompileしてcode bundleにし、build toolが読み込んで評価する。評価にUCMは要らない。[build sources / UCM](../build-sources/ucm.md)を参照)。実行形式には`.uc`を`unisonrt`で実行する方式と、self-contained bundleを使う方式がある。現状bundleはexperimentalなので、利用前に動作確認する。

この分離から、queryのたびに全build sourceをUCMへ投入する必要は導かれない。source frontendとlazy loadの要件は[build sources / UCM](../build-sources/ucm.md)に委ねる。

## transport に必要な互換性

定義と serialized value を worker へ配布するには、少なくとも次を区別する。

- runtime の version / 実行形式（`unisonrt`、bundle）
- serialize format / codec の version
- definition hash と、それを取得・保存・decode できる範囲
- build tool / worker 更新時の互換性

content-addressed definition hash は定義の同一性に有用だが、runtime / codec 互換性や broker protocol version、認証・権限を全て代替しない。object reference に必要な runtime compatibility を関連付ける一方、長期保存の Action identity とは分ける。

## Provider型の互換性

Unisonは名前ではなくdefinition hashによる同一性を基本とするため、別libraryが同名・同形に見える`Target<P>`やProvider型を持っていても、それだけで型互換になるとは限らない。言語非依存coreは`P`を解釈せず、runtimeへ型名だけを渡して任意の`P`を持つ`Target<P>`を自動復元できるとも仮定しない。

独立したrule module間の`Target<P>` / Provider互換性、必要な変換、error表示の検証は[compile cache](../caching/compile-cache.md)と[汎用ActionとProvider](../model/provider-and-action.md)に従う。

## 性能の実測項目

build toolとworkerのruntime選択では、定義load /依存補填 / deserializeの時間とcache効果、workerの実行overheadを測る。短命CLI / daemon、interpreter / JIT、graph評価の性能比較とJITに関する調査時点の注記は[compile cache](../caching/compile-cache.md)を正本とし、ここで性能を保証しない。

## 未検証前提・未決事項

- `.uc` / `unisonrt` / bundle のどの組合せで、未知定義補填と deserialize が成立するか。
- runtime / codec version をどう表示し、更新時にどこまで互換運用できるか。
- 独立 library 間の Provider 型互換性とerror表示。
- 短命 query と長寿命 daemon、interpreter / JIT で十分な性能が出るか。

関連: [definition loading](definition-loading.md)、[object references](object-references.md)、[build sources / UCM](../build-sources/ucm.md)。
