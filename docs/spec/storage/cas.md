# CAS: 内容 digest と immutable object

## 目的と scope

通常 file、ArtifactTree manifest、Action output を内容で参照する CAS の原則を定義する。内容 digest と storage backend の ETag、content address と create-only write の実現方法、多数の小 file に対する検証を区別する。

## モデル

```text
file / manifest / output bytes
  ↓ client側で内容digestを計算
内容に対応するobjectをcas/へ保存
  ↓
Artifact / ArtifactTree / ActionResultからdigestで参照
  ↓ 取得後に内容を検証
後続Actionの入力
```

CAS object は immutable content として扱う。同じ内容を別の digest へ任意に対応させたり、既存 reference が指す内容を mutable に置き換えたりしない。入力 root や ActionResult は、この不変 object への参照を保持する。

## 要件・制約

- client 側で内容 digest を計算し、取得・保存の各境界で内容を検証できるようにする。
- object reference は実体の検証に必要な digest / size を持つ。Codec 等の共通事項は [object references](../distribution/object-references.md) を参照する。
- ETag は backend / 操作によって意味が異なる metadata であり、汎用 CAS digest と同一視しない。
- serialized Unison object や Action key を、そのまま通常 file の CAS identity に混同しない。各 store の論理分離は [storage 全体](spec.md) に従う。
- digest 計算方法・canonical表現の具体仕様は新たに確定せず、Action Cache key との同一視もしない。Action Cache identity は [別 spec](../caching/action-cache-identity.md) を正本とする。

## create-only / conditional write

CAS では create-only put を利用できると、同じ内容 object の競合や不必要な上書きを抑える実装を検討できる。ただし create-only / conditional write は backend capability であり、全 backend が同じ API・整合性を持つ前提にはしない。

Cloudflare R2 では S3 API の conditional write を利用できる。RustFS 等の S3-compatible store を使う場合には、実際に使う API を contract test で確認する。conditional write が無い、または意味が異なる backend への実装詳細はここで一律には定めない。

immutable content という設計原則と、conditional write という実装手段を区別する。CAS の成立を特定の conditional write API へ依存させる記述にはしない。

## 多数の小 file と実測

小 file ごとの object fetch / upload 数を減らすため、ArtifactTree manifest、archive、bulk upload を検証する。評価では少なくとも次を測る。

- 入力取得とoutput保存のobject操作回数
- 小 file 群の latency / throughput
- manifest / archive を使った場合の改善と追加 cost
- local disk store と remote object storage の差

bulk 化は実体配置と操作回数の最適化であり、file の内容検証やインターフェース上の ArtifactTree の意味を変えない。現時点では単一の archive 方式を必須にしない。

## 未検証前提・未決事項

- digest 計算と検証を担う具体的な実装境界、missing / 不一致 object の扱い。
- 利用 backend が提供する create-only / conditional write の詳細な capability。
- manifest / archive / bulk 処理の適用単位と、実際の I/O 改善幅。
- CAS object の owner / root と GC は [retention and GC](retention-and-gc.md) の未決事項とする。

関連: [Cloudflare / R2](cloudflare.md)、[local execution](../execution/local-execution.md)。
