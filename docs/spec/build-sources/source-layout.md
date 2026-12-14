# source layout と discovery の解決

## 目的と scope

この spec は、query label から必要な Unison source または外部 discovery recipe を特定し、package metadata と対応付けるための要件を定める。package ごとの `BUILD.u` と中央集約方式のどちらを採用するかは決めず、cold 時を含む lazy load の制約を明確にする。

## モデル

検討対象は次の二つである。

package ごとの方式では、各 directory に `BUILD.u` 相当を置き、package label から対応する source を load する。外部 process による discovery を使う package では、同じ解決位置から discovery recipe を特定する。

中央集約方式では、任意の `.u` 群を事前に UCM project へ取り込み、query と definition の対応に基づいて対象 definition を選択評価する。この方式は小規模 PoC では扱いやすいが、definition 名による選択だけでは source load の範囲は絞られない。

どちらの方式でも、source tree、package metadata、label の対応を loader 側で管理する必要がある。Unison の definition / hash model を通常の file import model とみなし、source を取り込むまで package 依存が自動的に決まるとは仮定しない。

## 要件・制約

package label から適切な `.u` / external discovery recipe を一意に特定できなければならない。`BUILD.u` 相当の lazy load では、query label から source file と、その typecheck に必要な package 依存を一意に決める。依存先が別 subtree にある場合は、その package 定義も要求 target の依存 closure に含まれる。

cold 時に repository 内の全 build source を load / parse / typecheck する構成を通常の build の必須経路にしない。root が全 package を import する構造、全 target を集めた global registry の必須入力、通常 build からの repository 全体検索も同様である。

正規の依存方向は、各 target 定義から必要な rule library や dependency への参照である。必要な definition を選択的に評価しても、事前の中央集約 load が全域に及ぶなら lazy load の要件を満たさない。一方、`build //...` や repository 全体の検査など、明示的に全域を対象とする query では全域の評価が必要になる。

source / config に基づく外部 discovery の入力・実行規則と反復範囲は[target discovery](../planning/target-discovery.md)を正本とする。Action 出力を label 解決や package metadata の構築に使う場合は、[動的 graph 拡張](../planning/dynamic-graph.md)の規則に従う。

## 未決事項

`BUILD.u` 方式と中央集約方式のどちらを採用するか、または query と definition mapping を揃えて併用するかは未決である。package label、source file、package metadata、discovery recipe の具体的な対応表も定まっていない。

rule library、repo 共通設定、package / discovery 定義の cache key と更新範囲は、選択した layout と lazy load の双方を満たすか確認する必要がある。
