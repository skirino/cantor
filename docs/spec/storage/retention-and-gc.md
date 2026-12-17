# retention and GC: root と reference ownership

## 目的と scope

CAS、opaque な Unison definition / value、Action Cache を安全に保持・削除するために必要な owner / root / reference の論点を整理する。GC policy は未決であるため、ここでは対象と制約を定義し、具体的な削除規則は今後の設計対象とする。

## モデル

```text
repo / build / evaluation / Action Cache上の有効なentry
  ├─ ArtifactTree / ActionResult ─→ cas/のobject
  ├─ serialized root値 ───────────→ unison-objects/の依存closure
  └─ ActionResult / stdout / stderr等へのreference

各storeのownerがrootと参照関係を管理
  brokerは全payloadを解釈しないため、
  参照関係をbrokerだけへ委譲しない
```

root は単に bucket 内の prefix ではなく、どの有効な管理情報から生存 object をたどるかという設計対象である。owner は、その管理情報と参照の整合性、retention を担う責務として設計する。現時点で特定 process / repository / build への owner 割当てを確定しない。

## store ごとの論点

### `cas/`

- 入力 source、ArtifactTree、ActionResult、stdout / stderr 等からの参照を区別する。
- Action Cache entry から output が参照されている場合と、plan / build 側から直接参照されている場合を考慮する。
- 同じ content digest が複数の参照元から共有されるため、単一 consumer 都合だけで削除してよいとは仮定しない。

### `unison-objects/`

- build tool が publish した root 値から、型定義と依存 closure をたどれるようにする。
- worker の definition cache は高速化のための複製であり、shared object storage 側の publish / retention を代替しない。
- serialized value と型定義が同じ prefix でも、owner / retention が同じとは限らない。
- 未参照 definition の root 判定と GC、runtime / codec 更新時の残存 object の扱いは未決である。

### `action-cache/`

- Action key から ActionResult、CAS output 等への対応を root として扱う対象に含める。
- cache entry の削除と、entry から参照される CAS / log / result object の削除を区別する。
- stable Action identity、保存期間、共有範囲の設計と retention を結び付けるが、本 spec で TTL 等を定めない。

### `plan-cache/`

- 再生成できる最適化であり、他のstoreのobjectを参照しない([logical stores](logical-stores.md))。entryは、いつでも、単独で削除してよい。storeごと消してもよい。
- 保持の方針は、容量または経過時間による、cacheとしてのevictionに限る。到達可能性の計算(root、参照)は、要らない。
- 具体的な容量や期間は、実測のあとで決める。

## worker local cache と remote CAS の分離

worker local の definition cache、container / host 上の disk cache、remote CAS は別の層である。

- local cache の eviction は、shared CAS や `unison-objects/` の canonical object を削除する操作ではない。
- ephemeral disk の消失を shared object の消失と混同しない。
- worker が cache を失っても、必要 object が publish 済みなら再度取得する構成を検証する。
- 逆に local cache にだけある未定義 / object が実行を成功させる偶然に依存しない。
- remote worker と worker local definition cache をどの単位で GC するかは、それぞれ別に設計する。

## 未決事項

- 各 store の owner、root の具体表現、reference ownership の管理方法。
- CAS、opaque definition / value、Action Cache の到達可能性と GC。
- cache entry と参照 object の削除順序、実行中の参照保護、異常終了後の整合性。
- remote / local cache の retention、cache 単位、更新・ eviction policy。

現時点では TTL、世代数、mark-and-sweep の詳細、cache hit の有無による存続条件などを決めない。保持政策と実測対象を先に決めず、いずれかの object 群を自動で無期限保存する前提も置かない。

関連: [storage 論理分離](spec.md)、[CAS](cas.md)、[definition loading](../distribution/definition-loading.md)。
