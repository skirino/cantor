# 論理storeとobject保存責務

## 目的とscope

用途とidentityが異なるobjectを、同じobject storage基盤上でどう分け、どのprocessが保存するかを定義する。

## 論理store

少なくとも次のprefix / storeを区別する。

| 論理store | 保存するもの | identity / 参照 |
| --- | --- | --- |
| `cas/` | 通常file、ArtifactTree manifest、Action output等の不変bytes | 内容digestと、ActionResult等からのreference |
| `unison-objects/` | serialized value、データ型の定義のopaque bytes | definition hash、object reference、codec / runtime compatibility |
| `action-cache/` | Action keyからAction Resultへの対応 | 安定したcanonical ActionSpecに基づくAction identity |
| `plan-cache/` | plan側のcache: [compile cache](../caching/compile-cache.md)、[discovery cache](../caching/discovery-cache.md)、[instantiation cache](../caching/instantiation-cache.md)、動的graph拡張の結果のcache | 各cacheのspecが定めるkey(source / config、読み取り集合、cantor-buildの版など) |

`plan-cache/`は、他の三つのstoreとは別のstoreとする。identityが異なり(上の表)、性質も異なるためである。

- **再生成できる**: 中身は、source / config から計算し直せる最適化であり、失っても、結果は変わらない(遅くなるだけ)。再利用の正しさは、keyと読み取り集合で保つ([instantiation cache](../caching/instantiation-cache.md))。
- **他のstoreを参照しない**: entryは、`cas/`や`unison-objects/`のobjectを参照しない。そのため、entryの削除は、他のstoreの到達可能性に影響せず、どのentryも、いつでも削除してよい。
- **cacheの選択の対象外**: [cacheの使い方](../caching/cache-usage.md)の読み書き / 読み取り専用 / 使わない、は、このstoreには及ばない。
- **共有しない(初期)**: 利用者(または、build tool)ごとのlocalなstoreに置く。keyには、cantor-buildの版が入っている([cache の責務分離](../caching/spec.md#plan側のcacheとcantor-buildの版))ため、将来、共有しても、版の違いで取り違えない。

論理分離は、必ず別bucket /別accountにすることを意味しない。一方、同じbucketに置けることは、四つのidentityやretentionを一つにしてよい理由にはならない。

`unison-objects/`のopaque bytesはUnisonの高級な値transportに使う。長期保存のAction keyは[Action Cache identity](../caching/action-cache-identity.md)を正本とし、serialize formatやdefinition transportと混同しない。各storeのowner / root / retentionは[retention and GC](retention-and-gc.md)で定義する。

## 保存経路

```text
build tool / worker
  ├─ Artifact / output bytes ───────────→ cas/
  ├─ root値・型定義・cache値 ───→ unison-objects/
  └─ Action key / Resultの対応 ─────────→ action-cache/
         │
         └─ referenceをprotocolで受け渡す ─→ broker / 他process
```

- workerが実行に必要な入力実体と依存定義を取得でき、実行output / resultを対応するstoreへ保存できるようにする。
- build tool側はroot値だけでなく、依存closureを含めてpublishする。rootだけで全環境が自動生成されるとは仮定しない。
- brokerはjob状態とreferenceを扱い、opaque payloadや全参照関係を解釈しない。
- client側で内容digestを計算・検証し、ETagを汎用CAS digestと同一視しない。
- object referenceにdigest、size、codec、必要なruntime compatibilityを関連付ける。必要情報は[object references](../distribution/object-references.md)に従う。

多数の小fileを一つずつupload / downloadするcostを減らすため、ArtifactTree manifest、archive、bulk uploadを検証する。bulk化は実体配置と操作回数の最適化であり、CAS digestと個々の実体の検証を曖昧にしない。対象と測定項目は[CAS](cas.md)を正本とする。
