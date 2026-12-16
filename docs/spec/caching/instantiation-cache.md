# instantiation cache

## 目的と scope

この spec は、target ID とその definition から `Target<P>` / `TargetSpec` を計算する target instantiation の結果の再利用を扱う。compile cache、discovery cache、Action Cache とは別に、instantiation が依存する入力を識別する。

target instantiation は plan 構築側の計算であり、Action(外部実行)ではない。結果の再利用は最適化であり、必要性は PoC の測定後に判断する。保存先(どの store に置くか)は未決である。

## モデル

instantiation cache は、target ID、定義の version、configuration、依存する discovery 結果等から作る。結果を再利用しても、必要な依存 closure の graph と正規化済みの target 表現は、cache を使わない instantiation と同じでなければならない。

同じ target が複数の dependency から参照されるなら、target ID 等で memoize して一度だけ instantiate する。Unison は strict 評価が基本であり、明示的な thunk によって遅延するため、必要時の instantiation と memoization を cache hit の有無にかかわらず明示する。

## 読み取り集合による再利用の判定

target instantiationは、`Build` abilityを通じてsource / configを読める([typed rule](../language-rules/typed-unison-rules.md))。読んだものは、[discoveryと同じ](../planning/target-discovery.md)読み取り集合として記録される。

- instantiationの結果は、読み取り集合と対にして保持する。
- 再利用するのは、読み取り集合(読んだfileの内容digest、列挙したdirectoryの結果、存在しなかったpath)が、現在のsnapshotと完全に一致する場合に限る。一つでも異なれば、再度instantiationする。
- 読み取り集合に含まれないfileの変更は、再利用を妨げない。
- rule libraryや定義の違いは、Unisonの定義のhashとして、keyに入る。
- 照合は、要求targetのinstantiationに必要なfileだけを対象にし、repository全域の走査を必要としない。

## 要件・制約

cache によって全 target の eager 登録や全 target list の生成を必要としてはならない。query 起点の target instantiation を維持し、要求 target の依存 closure に必要な target だけを instantiate する。

key には、対象定義だけでなく、instantiation が参照する configuration と discovery dependency を反映する。依存する discovery 結果が変わった場合に古い結果をそのまま使わないことが必要だが、その追跡方法は確定していない。

target instantiation の結果を IR 生成や Action Cache と同一の key で扱わない。[動的 graph 拡張](../planning/dynamic-graph.md)の結果は、入力 Artifact の内容 digest と拡張の定義・configuration を鍵に cache できる。ただし、拡張を経ずに Action 出力から Provider や target を再計算する経路を、cache の更新方法として追加しない。

## 未決事項

- instantiation cache の依存追跡と invalidation をどう実装するか。definition、rule library、repo 共通設定、configuration、package / discovery 定義の変更を、どの単位で結果へ伝えるかを決める必要がある。一つの build は単一の configuration を使うため、configuration は key の入力であり、configuration ごとの部分 graph や依存式を持たせる必要はない。
- 保存先。discovery cache、動的 graph 拡張の結果の cache と合わせて、どの store に置くか、または store として独立させるかを決める([logical stores](../storage/logical-stores.md))。
