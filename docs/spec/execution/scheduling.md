# scheduling: graph 確定と Action の開始

## 目的と scope

query 起点の評価 / discovery、graph の確定、Action 実行、動的 graph 拡張の順序を定義する。worker crash 等の異常系については、現時点の検証対象と未決事項を明確にする。

## 基本の進行

```text
query / target pattern
  ↓
repo 共通設定と target 名の解決
  ↓
必要な package の評価 / 外部 discovery
  ↓ 依存を再帰的に解決
必要な部分 graph を確定 / freeze し、検証
  ↓
依存関係上、準備できた Action を broker 経由で実行
  ↓ 拡張点の入力 Artifact が確定
動的 graph 拡張の評価 → 追加分の検証 → graph へ追加
  ↓
追加された Action を実行
```

graph 確定前の finite な target discovery は許可する。discovery の対象と入力は query、package 規則、source / config 等から決まる。Action 出力から graph への反映は、[動的 graph 拡張](../planning/dynamic-graph.md)を唯一の経路とする。scheduler は、確定した graph と、拡張として検証済みの追加分以外に、実行中に target や edge を追加しない。

動的拡張を使わない build では、依存 closure 全体を確定してから Action を開始してもよい。確定済みの部分 graph の Action を、他の target の評価 / discovery や動的拡張と並行して実行してもよい。

```text
確定済みの部分 graph ─→ 準備できた Action ─→ 実行
未評価の依存候補 ─────→ 評価 / discovery ─→ graph に追加して確定
実行済み Action の出力 → 動的拡張 ──────→ graph に追加して確定
```

## 要件・制約

- 通常 Action は、その Action と推移的な依存関係が確定・検証された graph に基づいて開始する。
- 拡張の結果に依存する Action は、拡張の評価と追加分の検証が終わってから開始する。拡張に依存しない Action は拡張を待たなくてよい。
- 動的拡張以外の経路で、ActionResult によって Provider、dependency、target を追加・変更しない。
- 実行時に初めて分かる出力内容 digest は ActionResult / Artifact として扱う。事前に必要なのは出力 path、ArtifactTree、および拡張点となる依存の宣言である。
- scheduler / broker が Provider や言語 metadata を解釈する設計にはしない。拡張の評価は engine 側の責務とする。

## 同じbuildの中の重複Action

一つのbuildの中では、同じAction keyを持つActionは、**一回だけ実行する**。複数のtargetが同じActionを要求した場合(たとえば、同じtoolchainの取得Action)、実行中に同じkeyが要求されたら、その結果を待ち、共有する。

- 実行が失敗した場合は、待っていた要求にも、同じ失敗を返す。失敗は[cacheされない](../caching/action-cache-identity.md)ため、次のbuildでは再実行される。
- 複数のclientやbuildにまたがる重複の扱い(dedup)は、次の異常系の課題とする。

## remote基盤に接続できない場合

- buildの開始時に、指定されたremote(broker、object storage)に接続できない場合は、**errorとする**。黙ってlocalの実行へ切り替えない。platformの違い(Linux向けのActionをmacOSで実行できない)や、cacheの共有の有無で、結果の意味が変わるためである。
- localで実行したい場合は、利用者が、[設定](../build-sources/settings.md)で、remoteを使わないことを明示する。
- buildの途中で接続が切れた場合は、下の異常系の課題に従う。

## workerの待ち

- 対象platformのworkerが、すべて使用中の場合は、Actionを待たせる(queueに入れる)。
- 対象platformのworkerが、一つも登録されておらず、一定の時間がたっても現れない場合は、errorとする。待つ時間は、[設定](../build-sources/settings.md)で決められる。
- localのworkerが、起動の途中である間は、登録されるまで待つ([local execution](local-execution.md))。

## 異常系

Actionは、hermeticであり、出力はworkerのsandboxの中にしか残らず、cacheへの公開は成功時だけ・先勝ちである([Action Cache](../caching/action-cache-identity.md))。そのため、Actionを実行し直しても、結果の意味は変わらない。この性質を前提に、次を定める。

- **workerの喪失**: Actionの実行中にworkerが失われた(接続が切れた、後述のleaseが切れた)場合、そのActionは、別のworkerで**再実行する**。試行は、最初の実行を含め、**最大3回**とする。3回とも失われたら、失敗とし、試行の回数を含むerrorで返す。
- **retryしないもの**: Action自体の失敗(終了状態が0でない、timeout、宣言した出力が無い)は、Actionの**結果**であり、retryしない。入力のobjectが無い、Action objectを読めない、といったworkerの処理のerrorも、そのjobのerrorとして返し、retryしない(原因が、別のworkerで直るとは限らないため)。
- **lease**: workerにjobを渡してから、結果が返るまでの猶予は、Actionのtimeoutに30秒を足したものとする。これを過ぎても結果が返らないworkerは、失われたものとして扱う(接続を閉じる)。leaseは、brokerへの依頼に含まれる制御情報であり、brokerはActionの中身を解釈しない。
- **利用者による中断・build toolの終了**: build toolとbrokerの接続が閉じると、workerは、実行中のActionのcommandを止める([利用者による中断](build-results.md#利用者による中断))。止められたActionの結果は、捨てる。commandが生成した子processは、止まるとは限らない。
- **fail-fast**: 失敗した後は、新しいActionを始めない。すでに実行中のActionは、完了まで待つ。
- 複数のclientやbuildにまたがる、同じActionの重複(dedup)は、扱わない。同じbuildの中では、[一度だけ実行する](#同じbuildの中の重複action)。

## 未検証前提・未決事項

- 評価、動的拡張、実行を重ねた場合の終了条件、必要 closure の検査範囲、cache 効率を確認する。
- storageの異常(接続できない、書き込みに失敗する)の扱い。buildの途中でobject storageへの接続が切れた場合。
- 子processの回収(commandが作った孫processを、取り消しや時間切れで止める方法)。

関連: [execution 全体](spec.md)、[broker protocol](../distribution/broker-protocol.md)、[Action Cache identity](../caching/action-cache-identity.md)。
