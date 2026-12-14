# scheduling: graph 確定と Action の開始

## 目的と scope

query 起点の評価 / discovery、静的 graph の確定、Action 実行の順序を定義する。将来の評価・実行 pipeline と、Action 結果によって graph を変える dynamic graph を区別する。worker crash 等の異常系については、現時点の検証対象と未決事項を明確にする。

## 基本の進行

初期は、要求 target の必要な依存 closure の評価と discovery を終えてから、通常の build Action を開始する。

```text
query / target pattern
  ↓
repo 共通設定と target 名の解決
  ↓
必要な package の評価 / 外部 discovery
  ↓ 依存を再帰的に解決
必要な依存 closure の graph を確定 / freeze
  ↓
静的 graph IR の検証
  ↓
依存関係上、準備できた Action を broker 経由で実行
```

graph 確定前の finite な target discovery は許可する。ただし、discovery の対象と入力は query、package 規則、source / config 等から決まり、通常の build Action の出力には依存しない。scheduler は確定した graph の依存関係を超えて、実行中に target や edge を追加しない。

## 将来の評価・実行 pipeline

将来は、graph 確定済みで準備できた Action から先に実行し、残りの target 評価 / discovery と Action 実行を pipeline 化してもよい。

```text
確定済みの部分 graph ─→ 準備できた Action ─→ 実行
未評価の依存候補 ─────→ 評価 / discovery ─→ graph に追加して確定
```

この pipeline は scheduling と frontend の並行化に関する検討であり、次の feedback を許可するものではない。

```text
Action を実行
  ↓
出力 file / manifest / test result を読む
  ↓
新しい target / graph edge / Provider を追加する
```

Action の実行結果は Artifact として後続 Action に渡せるが、plan や graph へ戻さない。graph 確定後の検査・集計も read-only query として扱う。

## 要件・制約

- 通常 Action は、その Action と依存関係が確定した graph に基づいて開始する。
- 初期実装では必要 closure の確定後に開始し、将来の早期開始を dynamic graph の口実にしない。
- 評価と実行を重ねても、ActionResult によって Provider、dependency、target を再計算しない。
- 実行時に初めて分かる出力内容 digest は ActionResult / Artifact として扱う。事前に必要なのは出力 path、ArtifactTree、target、graph edge の宣言である。
- scheduler / broker が Provider や言語 metadata を解釈する設計にはしない。

## 異常系の現時点での扱い

PoC / remote execution の段階では、少なくとも次を試す。

- worker crash、処理中の lease、重複した Action 依頼
- missing object、定義依存の取得失敗、deserialize 失敗
- retry、cancellation、timeout
- 出力・ActionResult・Action Cache の結果整合性

これらの詳細な error 処理規約は未決である。現時点では、crash や missing object を一律に retry 可能 / 不可能と分類せず、何回 retry するか、lease をどの粒度で持つか、cancellation と結果確定をどう調停するかも定めない。dedup の範囲、部分出力の扱い、cache へ結果を公開する時点も同様に、実装と実験の対象とする。

## 未検証前提・未決事項

- 評価と実行を pipeline 化した場合の終了条件、必要 closure の検査範囲、cache 効率を確認する。
- broker / storage の異常系、duplicate Action の dedup、lease の粒度と結果整合性を設計する。
- 前述の異常を観測できることと、その回復 semantics が決まっていることは別である。本 spec は後者を仮定しない。

関連: [execution 全体](spec.md)、[broker protocol](../distribution/broker-protocol.md)、[Action Cache identity](../caching/action-cache-identity.md)。
