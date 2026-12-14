# Actionの分割粒度

## 目的と scope

この spec は、rule 作者がActionを分割する際の判断基準を定める。個々のActionのschedulerや実行protocolは[execution](../execution/spec.md)に委ねる。

## 分割の判断

Action の分割は rule 作者が選ぶ。小さな Action を多数 remote 実行する overhead と、大きな Action 全体を再実行する cost の双方を考慮する。build plan 上で完結する小さな純粋計算まで、無理に remote Action にしない。

分割によってreuse / cache /並列実行の単位が変わる一方、object transferやworker起動の回数も変わるため、実workloadで比較する。

出力内容に応じた target や graph edge の追加は[動的 graph 拡張](../planning/dynamic-graph.md)の規則に従い、Action の分割粒度とは独立である。分割は executor と cache の粒度の調整である。ただし、拡張点となる出力を持つ Action の分割は、拡張が評価される時点を変える。
