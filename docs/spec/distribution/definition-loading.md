# definition loading: データ型定義の同期

## 目的と scope

worker が受け取る serialized な Unison value(Action object など)を deserialize するために必要な**データ型の定義**を、object storage から取得して補う model を定義する。

worker が実行するのは、worker 自身の code(bootstrap と Action の実行基盤)である。build tool から term(関数・code)を配布して worker に実行させることはしない。

## Action object はデータのみ

Action object は、[ActionSpec](../execution/action-semantics.md)を表すデータであり、関数や code を含まない。Action の実行に必要な情報はデータとして揃っており、その解釈と実行は worker が元々持つ code が担う。

このため、worker が補うのは deserialize に必要な型の定義であり、term ではない。型の定義を補えても、worker が解釈できない新しい意味を持つ Action を実行できるようにはならない。そのような Action は worker の実装更新を要し、Action protocol version と executor / tool identity で区別する。

## 型定義の補填

Unison の公式 model では、受信側が不足する hash を調べて要求し、依存を同期して cache する。今回は、この補填先を共有 object storage へ寄せる構成を試す。

build tool 側は serialized root 値を publish する際、そこから参照される型の定義と依存を hash から取得可能な形で publish する。worker は root を参照し、未知の型の hash を検出するたびに定義を取得して、依存を再帰的に補う。

参考: [The big idea: distributed programming と typed durable storage](https://unison-lang.org/docs/the-big-idea)。

```text
build tool
  serialized root値をpublish
  ＋ rootから参照される型定義と依存をhashでpublish
                              │
                              ▼
                     unison-objects/

fresh worker
  bootstrapだけで起動
    ↓
  root objectを取得し、未知の型hashを検出
    ↓
  object storageから型定義を取得
    ↓
  その依存hashも再帰的に補う
    ↓
  deserialize
    ↓
  worker localのdefinition cacheへ保存
```

root serialized object だけで deserialize の環境が自動的に作られるとは仮定しない。依存する型の列挙・publish・cache の単位は実装対象である。

## bootstrap と既存 cache の扱い

worker の bootstrap は、共通 protocol、broker / storage client、deserialize、型定義の補填、process 実行に必要な共通基盤と、Action の実行基盤とする。

PoC では次の二つの状態を区別して確認する。

- **fresh worker**: 型定義 cache が無い worker で、build tool 側で新しく定義したデータ型を含む Action object を deserialize できる。
- **cache 済み worker**: 二回目以降に definition transfer が減り、worker local cache から利用できる。

既存 cache を落とした状態でも deserialize できることを確認する必要がある。worker local definition cache は高速化のための保存領域であり、共有 `unison-objects/` に未 publish の定義があっても動作するという前提にはしない。

## 要件・制約

- worker は UCM / codebase なしで起動し、build tool の memory へ暗黙に access しない。
- 定義の実体は object storage に置き、broker は reference だけを中継して payload を解釈しない。
- worker は補填した定義から code を実行しない。
- 型とその依存を再帰的に補えるまで、root 値の deserialize 完了を仮定しない。
- 補填に必要な storage protocol と adapter は実装する。`Value.load` 等を呼ぶだけで object storage へ自動接続される既存機能はない。
- runtime version、serialize format、hash で補える依存範囲を確認し、互換性を [runtime compatibility](runtime-compatibility.md) で扱う。
- worker local definition cache と、長期保存の Action Cache の identity を混同しない。

## 未検証前提・未決事項

- UCM なしの `unisonrt` / bundle で、不足する型 hash の列挙・取得・保存・deserialize をどこまで通常の Unison library で構成できるか。
- definition hash と serialized bytes の mapping、依存の列挙と publish 形式。
- cache 済み worker と tool / runtime を更新した際の codec 互換性。
- definition transfer の回数・時間、cache hit 時の改善、local / remote での差。
- object の owner / root と GC は [retention and GC](../storage/retention-and-gc.md) の未決事項とする。

関連: [distribution 全体](spec.md)、[object references](object-references.md)、[local execution](../execution/local-execution.md)。
