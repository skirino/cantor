# evaluation cache

## 目的と scope

この spec は、target ID とその definition から `Target<P>` / `TargetSpec` を計算する target 評価の再利用を扱う。compile cache、discovery cache、Action Cache とは別に、評価が依存する入力を識別する。

## モデル

evaluation cache は、target ID、定義の version、configuration、依存する discovery 結果等から作る。評価結果を再利用しても、必要な依存 closure の graph と正規化済みの target 表現は、cache を使わない評価と同じでなければならない。

同じ target が複数の dependency から参照されるなら、target ID 等で memoize して一度だけ評価する。Unison は strict 評価が基本であり、明示的な thunk によって遅延するため、必要時の評価と memoization を cache hit の有無にかかわらず明示する。

## 要件・制約

cache によって全 target の eager 登録や全 target list の生成を必要としてはならない。query 起点の target instantiation を維持し、要求 target の依存 closure に必要な target だけを評価する。

評価の key には、対象定義だけでなく、その評価が参照する configuration と discovery dependency を反映する。依存する discovery 結果が変わった場合に古い評価結果をそのまま使わないことが必要だが、その追跡方法は確定していない。

target 評価の結果を IR 生成や Action Cache と同一の key で扱わない。[動的 graph 拡張](../planning/dynamic-graph.md)の結果は、入力 Artifact の内容 digest と拡張の定義・configuration を鍵に cache できる。ただし、拡張を経ずに Action 出力から Provider や target を再評価する経路を、cache の更新方法として追加しない。

## 未決事項

evaluation cache の依存追跡と invalidation をどう実装するかは未決である。具体的には、definition、rule library、repo 共通設定、configuration、package / discovery 定義の変更をどの単位で評価結果へ伝えるかを決める必要がある。configuration 依存の式にするか、configuration ごとに部分 graph を構成するかという表現上の選択とも切り分けて検討する。
