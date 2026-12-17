# broker protocol: BrokerEnvelope

## 目的と scope

broker が routing と job 調整を行うために必要な制御情報を、opaque な Unison payload から切り離して定義する。ActionSpec の意味や JSON schema の正本をここで新設せず、現時点の概念 model と未設計部分を区別する。

## モデル

概念上の envelope は次の情報を持つ。

```text
BrokerEnvelope
  job ID / attempt
  Action object reference
  worker pool / scheduling requirements
  lease / deadline / cancellation
```

`Action object reference` は object storage に保存された serialized Action object を指す。Action object は関数や code を含まないデータであり、worker はその実体を取得し、必要な型定義を補填して deserialize し、自身の code で実行する。command、入力 tree、宣言 output 等は ActionSpec 側の概念であり、broker が編集・検査する field として複製しない。

```text
build tool                         broker                         worker
    │ Action objectをstorageへpublish │                              │
    │──── reference + 制御情報 ──────→│──── reference + 制御情報 ───→│
    │                                │                              │
    │                                │       object storageから実体と依存を取得・deserialize
```

大きな値、Artifact、stdout / stderr、ActionResult の実体を envelope に inline 格納しない。broker は reference を扱うが、serialized bytes の型や意味を解釈しない。

## 要件・制約

- job ID / attempt は同じ job の制御と観測に必要な概念として扱う。ここで retry 条件や完結条件を定めない。
- worker pool / scheduling requirements は routing に必要な要件を表す。platform(configuration の対象 platform)もこれに含まれ、broker は適合する worker にだけ dispatch する。言語 rule や Provider の解釈には使わない。一つの broker は、configuration の異なる複数の client と worker からの接続を受け付ける([対応platform](../execution/platform.md))。
- lease / deadline / cancel は必要な制御項目である。workerの喪失時の再実行、lease、中断時の取り消しは、[scheduling](../execution/scheduling.md#異常系)に従う。複数clientにまたがる重複実行と、結果公開時点の semantics は未決とする。
- payload の schema evolution は broker に持ち込まない。
- broker protocol versioning、認証、権限、runtime / codec compatibility は別途管理する。Unison definition hash がこれら全ての運用 version を代替するとは扱わない。
- object reference の digest / size / codec 等は [object references](object-references.md) に従う。

## schema と version の現時点の位置付け

本 spec の field 列は必要な概念を示すものであり、確定した JSON schema ではない。現時点では wire format、field の必須 / optional、例外的な状態表現を設計していないため、**JSON schema だけを protocol の正本にはしない**。

実装時には外部 process 境界であることを踏まえて、明示的な protocol versioning と runtime 検証を設ける。一方で、Unison object の schema version、broker envelope の protocol version、runtime / codec version を一つの番号に混同しない。

認証・権限についても reference の所有や Action の意味から自動的に解決されると仮定せず、broker / storage の運用設計として別に管理する。

## 未検証前提・未決事項

- job ID の採番、attempt の扱い、duplicate Action の dedup 範囲。
- worker crash、missing object、deserialize 失敗の結果整合性。
- 上記を表す具体的な message / error schema、wire encoding。
- protocol version の交換、認証・権限の具体的な運用方式。

異常系を未設計のまま留めるため、この spec では特定の異常を「常に再実行可能」「常に失敗」とは定義しない。

関連: [execution scheduling](../execution/scheduling.md)、[definition loading](definition-loading.md)、[runtime compatibility](runtime-compatibility.md)。
