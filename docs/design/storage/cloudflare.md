# Cloudflare: R2 / Workers / Durable Objects / Containers

## 目的と scope

object storage と remote execution の有力な backend 候補として Cloudflare 構成を定義する。各 service の役割、R2 conditional write、Durable Object の shard、placement、container の ephemeral disk、local 開発の限界を明確にする。実現性と性能は検証対象であり、最終採用を前提にしない。

## 役割

| 役割 | 候補 |
| --- | --- |
| CAS、blob、Action Cache の永続 storage | R2 |
| 認証、routing、submission、結果取得 API | Cloudflare Workers |
| job 状態、dedup、lease、worker coordination | Durable Objects |
| 実際の Action 実行 | Unison worker を動かす container / host。Cloudflare Containers も候補 |

Cloudflare Workers という名称と、build system の remote execution worker は区別する。通常の Workers は broker / API に向き、compiler 等を実行する Unison worker は別の実行 process として扱う。

R2 上でも `cas/`、`unison-objects/`、`action-cache/` の論理分離を維持する。巨大な bytes を Durable Object や broker message に置かず、object storage 上の実体への reference だけを制御側で扱う。

## R2 と conditional write

R2 は S3 API の conditional write をサポートし、CAS の create-only put 等への利用を検討できる。ただし、これは R2 が提供する backend capability であり、内容 digest や ETag の代替ではない。CAS 原則は [CAS](../../spec/storage/cas.md) を正本とする。

client 側の digest 検証、object storage 上の実体への参照、broker の opaque payload 原則は維持する。`Value.load` 等の Unison 機能だけで R2 へ自動接続されるわけではなく、定義同期 protocol と storage adapter が必要である。

参考: [R2 conditional operations](https://developers.cloudflare.com/r2/api/s3/conditional-operations/)。

## Durable Object の shard

Durable Objects は job 状態、dedup、lease、worker coordination に使い、Action payload を解釈する場所にはしない。全 build を単一の global Durable Object へ集中させ、bottleneck を作らない。

初期は build 単位等の shard を選び、後から分割できるようにする。これは初期候補であり、lease 粒度や異常時の結果整合性を確定する記述ではない。broker protocol の未決事項と併せて設計する。

参考: [Durable Objects](https://developers.cloudflare.com/durable-objects/what-are-durable-objects)。

## container / host と ephemeral disk

Cloudflare Containers は任意言語・runtime、full filesystem を扱えるため、Unison worker の実行先として検証する。実際の採用可否、cold start、資源制約、broker との接続は実験で確認する。

container disk は原則 ephemeral なので、次を区別する。

- worker local definition / code cache の warmness
- container 再起動・cache 失効による再取得
- R2 等にある shared object の永続性
- CAS / Action Cache の retention / GC

local cache の消失を remote object の消失と同一視しない。worker cache warmness と cold start が実行時間に与える影響を測る。

参考: [Cloudflare Containers](https://developers.cloudflare.com/containers/)。

## bucket placement と実測

単一の R2 bucket が単一 region にあるわけではない。bucket の data placement / jurisdiction と、worker と storage の距離・latency は運用と実測で確認する。

1万〜10万 target の大規模化・測定も含め、少なくとも次を測る。

- 多数の小 file に対する操作回数、latency、throughput
- object / code / cache の取得と cache locality
- worker cold start と ephemeral disk の影響
- cloud 側の資源 limit、障害、認証を含む動作

## local 開発の限界

local 開発では Miniflare / workerd と local resource を使えるが、cloud 側の latency、cold start、cache locality、資源 limit、障害、認証を完全には再現しない。機能確認と、性能・障害の評価を分け、後者は deploy 後にも測る。

参考: [Workers local development](https://developers.cloudflare.com/workers/local-development/)。

## 未検証前提・未決事項

- Cloudflare Containers 上で Unison worker と動的 definition loading が成立するか。
- Durable Object の shard、dedup / lease と結果整合性の詳細。
- R2 の実効 latency、bulk 化効果、bucket placement / jurisdiction の運用。
- 障害・retry の semantics は [scheduling](../../spec/execution/scheduling.md)、[broker protocol](../../spec/distribution/broker-protocol.md) の未決事項とする。
