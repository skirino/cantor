# definition loading: 未知の定義の同期

## 目的と scope

全言語 rule と全 target type を事前 bundle しない fresh worker が、serialized root 値とその依存 closure を object storage から取得し、deserialize / 実行できる model を定義する。これは本設計の主要な未検証前提でもある。

## 公式 model と今回の構成

Unison の公式 model では、送信側が bytecode tree を渡し、受信側が不足する hash を調べて要求し、依存を同期して cache する。今回は、この定義補填先を共有 object storage へ寄せる構成を試す。

build tool 側は serialized root 値だけでなく、そこから参照される term / type と依存 closure を hash から取得可能な形で publish する。worker は root を参照し、未知 hash を検出するたびに定義を取得して、依存を再帰的に補う。

参考: [The big idea: distributed programming と typed durable storage](https://unison-lang.org/docs/the-big-idea)。

## publish と補填

```text
build tool
  serialized root値をpublish
  ＋ rootから参照されるterm / type / 依存closureをhashでpublish
                              │
                              ▼
                     unison-objects/

fresh worker
  bootstrapだけで起動
    ↓
  root objectを取得し、未知のtype / code hashを検出
    ↓
  object storageから定義を取得
    ↓
  その依存hashも再帰的に補う
    ↓
  deserialize / 実行
    ↓
  worker localのdefinition cacheへ保存
```

root serialized object だけで execution 環境が自動的に作られるとは仮定しない。依存 closure をどう列挙・publish・cache するか、どの単位で取得するかも実装対象である。

## bootstrap と既存 cache の扱い

worker worker の bootstrap は、共通 protocol、broker / storage client、deserialize、依存補填、process 実行に必要な共通基盤とする。検証対象の言語 rule や target type をここへ事前に全て入れない。

PoC では次の二つの状態を区別して確認する。

- **fresh worker**: 定義 cache が無い worker で、build tool 側だけに定義した新しい target type / Action type を補填・実行できる。
- **cache 済み worker**: 二回目以降に definition transfer が減り、worker local cache から利用できる。

既存 cache を落とした状態でも実行できることを確認する必要がある。worker local definition cache は高速化のための保存領域であり、共有 `unison-objects/` に未 publish の定義があっても実行できるという前提にはしない。

## 要件・制約

- worker は UCM / codebase なしで起動し、build tool の memory へ暗黙に access しない。
- 定義の実体は object storage に置き、broker は reference だけを中継して payload を解釈しない。
- term / type とその依存を再帰的に補えるまで、root 値の deserialize 完了を仮定しない。
- 補填に必要な storage protocol と adapter は実装する。`Value.load` 等を呼ぶだけで R2 へ自動接続される既存機能はない。
- runtime version、serialize format、hash で補える依存範囲を確認し、互換性を [runtime compatibility](runtime-compatibility.md) で扱う。
- worker local definition cache と、長期保存の Action Cache の identity を混同しない。

## 未検証前提・未決事項

- **UCM なしの `unisonrt` / bundle で、不足 hash の列挙・取得・保存・deserialize をどこまで通常の Unison library で構成できるかは重要な未検証前提である。**
- definition hash と serialized bytes の mapping、依存 closure の列挙と publish 形式。
- cache 済み worker と tool / runtime を更新した際の codec 互換性。
- definition transfer の回数・時間、cache hit 時の改善、local / remote での差。
- object の owner / root と GC は [retention and GC](../storage/retention-and-gc.md) の未決事項とする。

関連: [distribution 全体](spec.md)、[object references](object-references.md)、[local execution](../execution/local-execution.md)。
