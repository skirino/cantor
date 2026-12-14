# storage: CAS、Unison object、Action Cache の論理分離

## 目的と scope

同じobject storage基盤を使う場合にも、用途・identity・参照関係の異なるobjectを論理的に分離する。build tool / workerが保存する実体と、brokerが受け渡す参照の関係を定義する。

## 共通原則

`cas/`、`unison-objects/`、`action-cache/`を区別する。論理分離は必ず別bucket /別accountにすることを意味しないが、同じbucketへ置けることは三種類のidentityやretentionを一つにしてよい理由にはならない。

build tool / workerは実体をstorageへ保存し、brokerはjob状態とreferenceだけを扱う。brokerがopaque payloadや全参照関係を解釈しないため、storeごとのowner / rootをstorage側で設計する。

Unison object transportのidentityと長期保存のAction identityは別である。多数の小fileに対するbulk化は、各storeのidentityや内容検証を変えずに操作回数を減らす最適化として扱う。

## 小 spec

- [論理storeと保存責務](logical-stores.md): `cas/` / `unison-objects/` / `action-cache/`の用途と保存経路。
- [CAS](cas.md): 内容digest、immutable content、create-only / conditional write、小fileのbulk化。
- [retention and GC](retention-and-gc.md): storeごとのowner / root、定義・CAS・cacheのGC。
- [Cloudflare](cloudflare.md): R2 / Workers / Durable Objects / Containersの候補構成。

object referenceとAction keyの詳細は、それぞれ[object references](../distribution/object-references.md)と[Action Cache identity](../caching/action-cache-identity.md)を正本とする。
