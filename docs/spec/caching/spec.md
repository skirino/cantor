# cache の責務分離

## 目的と scope

この領域は、build の各処理と、その結果を保持する cache の purpose を対応付ける。source frontend、target discovery、target 評価、Action 実行、worker への code 配布を単一の cache identity で扱わない。

## 処理と cache

| 処理 | 内容 | 対応する cache |
| --- | --- | --- |
| 定義の compile | BUILD 相当の module や rule library を機械語、bytecode、中間表現などにする | [compile cache](compile-cache.md) |
| target discovery | 必要な source / config から target 群と依存を発見する | [discovery cache](discovery-cache.md) |
| target 評価 | 指定された target と依存を計算して `Target<P>` / `TargetSpec` を得る | [evaluation cache](evaluation-cache.md) |
| IR 生成 | 必要な node / edge を graph IR に出して確定する | ここでは独立した cache を定めない |
| Action 実行 | Action IR を executor に渡して結果を得る | [Action Cache の identity](action-cache-identity.md) |
| worker への定義配布 | serialized definition とその依存を worker へ提供する | [definition cache](../distribution/definition-loading.md) |

## 共通原則

それぞれの cache key は、その処理が依存する入力から作り、他の cache の保存形式や worker local の状態に安易に従属させない。特に worker への code 配布 cache と長期保存する Action Cache の identity を混同しない。

build 定義と rule library の incremental compile / cache は query 起点の lazy 評価と組み合わせる。repository 全体を単一 executable に compile / link することを実行の前提にせず、無関係な subtree の load や再 compile を要求しない。

小さな build CLI と長寿命の evaluator / compiler を分離してもよいが、これは実装形態の選択である。短命 CLI、daemon、Unison の interpreter / JIT の性能は確定済みの利点ではなく、測定して比較する。

## 子 spec

- [compile cache](compile-cache.md): module単位の再利用、cache identity、実装形態と性能の検証。
- [discovery cache](discovery-cache.md): graph確定前discoveryの入力と通常Actionとの境界。
- [evaluation cache](evaluation-cache.md): target評価結果に対する依存追跡。
- [Action Cache identity](action-cache-identity.md): 長期Action keyの正規化とtransportからの分離。

各cacheの具体的な入力、正規化、invalidationは子specを正本とする。
