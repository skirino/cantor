# cantor-build

## 目的

小さなbuild engineと、型付き言語上のbuild planライブラリを組み合わせたbuild systemを作る。build定義、言語rule、target間のmetadata受け渡しを単純なプログラミングモデルで表現しつつ、engine coreから言語固有の意味を分離する。

現時点では**Unisonを第一候補として検証**する。engine coreとexecution workerをUnisonで実装し、content-addressed code / value transportをdistributed executionに利用する。Haskellは`Target<P>`とDSL表現の比較基準とし、Unison固有の実現可能性はPoCで確認する。

## 基本的な設計原則

- engine coreは言語固有のtarget typeやcompilerの意味を知らない。
- 言語依存ruleはUnison libraryまたは外部processとして実装できる。論理的なcore / rule境界と、process境界は区別する。
- targetはquery起点で必要な範囲だけを評価・発見する。全targetのeager登録と単一巨大build executableを前提にしない。
- graph確定前のtarget discoveryはsource / configだけを入力にする。Actionの出力からtarget、graph edge、Providerを追加できるのは、検証された動的graph拡張だけである(追加のみ、確定済みの部分は変更しない)。
- localでもbuild tool、broker、workerを別processにし、remoteと同じAction意味論とreference-based protocolを使う。
- brokerはserialized Unison objectを解釈しない。実体はobject storageに置く。
- Hermit等のdeterministic / chaos実行は選択可能な実験機能であり、基本的なbuild経路の必須条件にはしない。

## Spec map

各文書が、その領域の入口とその領域全体に共通する事項の正本である。個々の論点の詳細は、入口から辿る小さなspecに記載する。

| 領域 | Spec | 主な内容 |
| --- | --- | --- |
| 共通model | [model](docs/spec/model/spec.md) | Target、Provider、metadata、Artifact、Actionの関係 |
| Build source | [build-sources](docs/spec/build-sources/spec.md) | source layout、UCM、definitionのload |
| 言語rule | [language-rules](docs/spec/language-rules/spec.md) | Unison製rule、外部process + JSON、coreとの境界 |
| Planning | [planning](docs/spec/planning/spec.md) | query解決、lazy evaluation、discovery、graph確定・検証 |
| Caching | [caching](docs/spec/caching/spec.md) | compile / discovery / instantiation / Action / definition cache |
| Artifacts | [artifacts](docs/spec/artifacts/spec.md) | ArtifactTree、generator、外部環境 |
| Execution | [execution](docs/spec/execution/spec.md) | 共通実行経路、local実行、scheduling |
| Distribution | [distribution](docs/spec/distribution/spec.md) | broker protocol、Unison object、未知定義の補填、runtime互換性 |
| Storage | [storage](docs/spec/storage/spec.md) | CAS、opaque object store、GC |
| Hermeticity | [hermeticity](docs/spec/hermeticity/spec.md) | 暗黙入力の禁止、toolchain、network、sandbox |
| Determinism | [determinism](docs/spec/determinism/spec.md) | Hermit、deterministic / chaos実行 |

[用語集](docs/spec/glossary.md)に、主な用語と、正本のspecへのリンクがある。

## 開発と背景

- [design](docs/design/README.md): specを実現する方法(API形、型、backend候補)。specの確定後に精査する
- [実装の現状](docs/development/status.md): 動くもの、未実装、簡略化していること
- [開発の手順](docs/development/dev-workflow.md): `scripts/dev.sh`でtestとbuildを行う
- [開発計画](docs/development/plan.md)
- [検証計画](docs/development/verification.md)
- [Bazel / Pantsに感じたpain points](docs/background/bazel-and-pants.md)

実装順序や既存toolとの比較は、仕様と分けて管理する。

## 記述上の扱い

spec内では、守るべき要件・不変条件と、現在の実装選択、未検証の前提、未決事項を区別する。概念例の型やAPIの記述は既存実装を表すものではない。

特に、UCMなしのfresh workerが未知の定義を補填できる機構と、実workloadにおけるruntime性能は重要な未検証事項である。設計の意図を記載することと、対応機構が存在することを確認したことは区別する。
