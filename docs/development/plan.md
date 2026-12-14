# 開発計画

この文書は、specの理解と実証のための順序を記録する。仕様の正本は[モデルspec](../spec/model/spec.md)と、そこから辿る各領域のspecとし、この計画を実現不可能な要件の根拠にはしない。

PoCではrepositoryや言語機能の規模を小さくしてよい。一方、全targetのeager登録を前提とする中心APIを採用すると後の設計変更が大きいため、query起点の評価は初期から意識する。また、全workerに全ruleを事前bundleしてしまうとUnisonの主要利点を検証できないため、未知definitionの補填は早い段階で試す。

## 第1段階: core IRとquery起点の評価

- 言語非依存の`TargetSpec`、Artifact、Action IRを定義する
- Unison製rule用の`Target<P>`と言語依存adapterの境界を確認する
- 単一queryに必要なtargetだけを評価する
- 依存closureに対するcycle、重複output、未定義参照の検証とgraph dump
- `//app:test`以外の無関係なsubtreeを評価せず、共有依存をmemoizeできるか確認する
- UCMでのsource更新、typecheck、definition解決、engine評価の経路を実験する

## 第2段階: discoveryと二つのrule実装方式

- 同じtargetをUnison製typed ruleと外部process + JSONの双方で生成する
- coreが同一の正規化済みgraph / Action IRを得られることを確認する
- discoveryによるtarget追加がgraph確定前に完了し、確定済み部分を変更できないことを確認する
- Actionの生成物の内容から動的graph拡張でtarget / Providerを追加でき、追加のみ・検証・有限性の不変条件を守ることを確認する
- generator Actionが`PythonLibraryInfo`等を公開できるUnison製rule pathを確認する
- `pythonLibrary` / `pythonTest`等が、手書きとgeneratorのtargetを同じ扱いで利用できることを確認する
- discovery cacheと通常Action Cacheを分けたinvalidationを確認する

## 第3段階: local broker / workerと動的code補填

- build tool、別processのbroker / worker、local disk object storeでActionを実行する
- opaque object referenceをbrokerで中継する
- 言語ruleを持たないfresh workerを、UCM / codebaseなしで起動する
- build tool側だけに定義した新しいtarget type / Action typeをworkerへ送る
- workerが未知のterm / typeの依存closureをstorageから補い、deserializeして実行できることを確認する
- 二回目にdefinition transferがcacheで減ることを測る
- definition cacheを含まないAction Cacheのkeyがruntimeを跨いで安定することを確認する

## 第4段階: remote execution / cache

- local protocolを変えずにobject storageとremote workerへ接続する
- 入力tree、command、output指定からAction CacheとCASへ保存・回収する
- worker crash、missing object、deserialize失敗、retry、cancellationを試す
- Cloudflareを採用するなら、Workers / Durable Objects / R2へ接続する
- Cloudflare Containers上のUnison workerも検討し、cold start、cache locality、ephemeral diskの影響を測る
- REAPI互換は初期の必須scopeにしない

## 第5段階: 外部Python environment

- `pyproject.toml + uv.lock`から環境ArtifactTreeを作る
- 検証とmanifest生成をActionとして構成する
- 環境全体を後続build / testの入力として使う
- 環境ArtifactTreeやmanifestの内容を動的graph拡張に使う場合に、不変条件を守ることを確認する

## 大規模化と測定

1万〜10万targetまで、機能だけでなくI/Oを含めて測る。

- package / module単位のindependent compile cache
- source更新からparse / typecheckまでの時間
- definitionのcode loadと依存補填時間
- graph評価とIR生成時間
- 新規process / daemon、interpreter / JITの比較
- discovery cache、evaluation cache、Action Cacheのhit時時間
- 無関係定義変更時の再処理量と、無関係subtreeをloadしないこと
- 独立rule module間のProvider互換性とerror表示
- 多数の小fileに対するR2 / local storeの操作回数、latency、throughput
- object / code / cacheのGCとretention
- 評価と実行のpipeline化

## Hermit実験

- 同一workerでstdout、stderr、exit status、artifact digestを比較する
- 異なるworker / kernel / CPUで比較する
- 非対応syscallや実行形態がfail closedになるか確認する
- 実行overheadを測る
- chaos seedで発見した問題の再現を確認する
