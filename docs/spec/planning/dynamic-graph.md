# 動的graph拡張

## 目的とscope

Actionが生成したArtifact / ArtifactTreeの内容(生成file一覧、manifest、生成source等)を読み、そこから新しいtarget、dependency edge、Providerを得ることを可能にする。[target discovery](target-discovery.md)がsource / configだけを入力にするのに対し、この拡張はActionの生成物を入力にする。

拡張の評価方法や型の形は扱わない。ここでは、拡張を許す際に維持する不変条件を定める。

## 動的拡張

**動的拡張**とは、確定済みのArtifactの内容を入力に、graphへtarget、edge、Providerを**追加**する評価である。

- 入力: 生成が完了し内容digestが確定したArtifact / ArtifactTreeの内容、およびsource / config。
- 出力: 追加するtarget、dependency edge、Provider、およびそれらに付随するActionSpec。
- 拡張の評価は通常のbuild Actionではなく、plan構築側の評価である。評価自体は外部の未宣言の状態(時刻、network、host file)に依存しない。

拡張を使う場合、その入力となるArtifactを生成するActionと、拡張結果に依存するtargetとの間の依存は、拡張が評価される前にgraph上で宣言されていなければならない。

## 不変条件

1. **追加のみ**。拡張は、確定済みの部分(target定義、dependency edge、Provider、ActionSpec、宣言output)を変更・削除しない。実行を開始したActionの入力と宣言outputも変更しない。
2. **決定性**。拡張結果は、入力Artifactの内容digestと拡張の定義・configurationから決まる。同じ入力からは同じ追加が得られ、digestを鍵にcacheできる。
3. **一貫性**。一回のbuild内で一度確定した拡張結果は、後からActionが再実行されても覆さない。
4. **検証**。追加分にも通常のgraph検証(label重複、未定義dependency、cycle、出力衝突、adapterの属性検証)を適用する。追加分と確定済みの部分の間のcycleや出力衝突も検査する。追加分を検証できるまで、その追加分に依存するActionを開始しない。検証に失敗した場合は、拡張の起点target、入力Artifactを含むerrorとする。
5. **有限性**。拡張がさらに拡張を生む連鎖には、有限の上限を設ける。上限の値と検出方法は未決である。
6. **拡張待ちの区別**。拡張の結果に依存する部分と、拡張前に確定できる部分を区別できなければならない。拡張前に確定できるActionは、拡張を待たずに開始できる。

## 入力にできる情報

当面、拡張の入力にできるのはArtifact / ArtifactTreeの**内容**に限る。次は入力にしない(未決事項参照): Actionのexit status、stdout / stderr、実行metadata、test結果。これらを拡張に使う場合は、Artifactとして明示的に出力させる。

## 他のspecとの関係

- Action出力をgraphに反映する唯一の経路は、この動的拡張である。拡張を経ない、暗黙のtarget追加やProvider再計算は行わない。
- 確定の単位とActionの開始条件は[graph freezing](graph-freezing.md)、metadataの区分は[metadata](../model/metadata.md)、schedulingは[execution scheduling](../execution/scheduling.md)に従う。
- 拡張結果のcacheは[evaluation cache](../caching/evaluation-cache.md)で扱う。

## 未決事項

- 拡張の起点をどう宣言するか(拡張点を持つtargetの表現)と、拡張待ちのProviderを参照した場合の扱い。
- exit status、stdout / stderr、test結果を入力にするか。
- Artifact内容の読み取り範囲とsize上限。巨大なArtifactTreeの一部だけを読む方法。
- 連鎖の上限値と終了検出。
- 生成物の非決定性(同じActionが異なる出力を生成する)がcacheと一貫性に与える影響。
- 拡張を評価するprocessと、worker側との責務分担。
