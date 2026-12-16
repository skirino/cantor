# build source、UCM、実行 runtime

## 目的と scope

この領域は、build 定義の source layout、Unison source を扱う frontend、compile 済み program の実行 runtime の役割分担を定める。

## 共通原則

Unison source の parse / typecheck / compile、source からの target discovery、target instantiationは別の処理である。UCM は Unison 製 build 定義を compile して code bundle にするコンパイラ(source frontend)であり、execution worker など compile 済み program の実行には不要である。詳細は[UCM と実行 runtime](ucm.md)を正本とする。

worker へ Action object(データ)とその型定義を配布する definition transport は、source を load して build 定義を評価する経路とは別である。前者は serialized definition の取得と cache、後者は source file、package 依存、frontend の呼び出しを問題にする。

source の取り込みと target instantiationの両方を、[query起点のlazy evaluation](../planning/lazy-evaluation.md)に従って必要な範囲へ限定する。definition の評価だけを選択できても、事前に全 build source を load / typecheck する方式ではこの要件を満たさない。

## 子 spec

- [UCM と実行 runtime](ucm.md): UCM が必須となる範囲、UCM なし実行、definition transport との境界、frontend adapter の未決事項。
- [設定file](settings.md): repo設定と、利用者・machine設定の二種類のfile、優先順位、読み込み。
- [rule libraryの入手](rule-libraries.md): Unison Shareから入手し、版の固定と取得をUnisonの仕組みに任せる方針。
- [source layout と discovery の解決](source-layout.md): package ごとの `BUILD.u`、中央集約方式、label から source / discovery recipe への解決。

この entrypoint では source layout と frontend adapter を選択しない。それぞれの方式と未決事項は子 spec を正本とする。
