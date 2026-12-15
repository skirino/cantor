# build model

## 目的と scope

この領域では、build plan を構成する共通語彙と、言語非依存 core が扱う表現を定義する。個別言語の attribute や compiler の意味は言語 rule / adapter に委ね、core の共通表現には持ち込まない。

## 共通語彙

| 語彙 | 責務 |
| --- | --- |
| Target | 依存解決の単位。core では `TargetSpec` として表し、Unison製 typed rule では公開情報 `P` を持つ `Target<P>` として扱う。 |
| Provider | target が consumer に公開する情報。`Target<P>` の `P` として構成され、宣言時に確定する値と Artifact への参照を含められる。 |
| 標準の公開情報 | engine core が解釈する公開情報。`P` とは別に `TargetSpec` が持つ。既定の出力と test 情報。 |
| Artifact | Action の入力・出力となる file または file 群への参照。directory 全体は `ArtifactTree` として扱える。出力内容が未実行でも、宣言された Artifact を build plan で参照できる。 |
| configuration | build の対象 platform と、利用者が渡す設定値。一つの build は単一の configuration を使う([configuration](../execution/platform.md))。 |
| Action | command、入力 Artifact、宣言された出力などを `ActionSpec` で記述する処理の単位。graph 構築時に定義し、言語 rule から直接起動しない。 |

`Target<P>` は言語依存 rule の型付き表現であり、core は `P` を解釈しない。typed rule と外部 rule adapter は、それぞれ core 向けの共通表現と `ActionSpec` へ接続する。core が解釈する情報は、標準の公開情報に限られる。個々の要素と変換時の保証は子 spec で定義する。

## 小 spec

- [Target とその共通表現](target.md): `Target<P>` と `TargetSpec`、標準の公開情報、target identity、宣言時の attributes / dependencies の責務を示す。
- [汎用 Action と Provider](provider-and-action.md): 任意の汎用 Action に型付きの公開情報を付け、通常の関数として rule を構成する方法を示す。
- [metadata の3段階](metadata.md): plan 構築時、graph query、Action 実行で得られる情報を分け、plan へ戻せる情報の境界を示す。

二系統の言語 rule 実装方式と core への接続は、[言語 rule と core の境界](../language-rules/spec.md)を参照する。
