# 動的graph拡張

## 目的とscope

Actionが生成したArtifact / ArtifactTreeの内容(生成file一覧、manifest、生成source等)を読み、そこから新しいtarget、dependency edge、Providerを得ることを可能にする。[target discovery](target-discovery.md)がsource / configだけを入力にするのに対し、この拡張はActionの生成物を入力にする。

discoveryとの分担は[planning](spec.md#discoveryと動的graph拡張の分担)に従う。拡張の結果は、read-only queryには反映されない([graph検証とread-only query](graph-validation.md))。

拡張の評価方法や型の形は扱わない。ここでは、拡張を許す際に維持する不変条件を定める。

## 動的拡張

**動的拡張**とは、確定済みのArtifactの内容を入力に、graphへtarget、edge、Providerを**追加**する評価である。

- 入力: 生成が完了し内容digestが確定したArtifactの内容、およびsource / config。基本形は、Actionが出力したJSON file(target attributesを含む)である。
- 出力: 追加するtarget、dependency edge、Provider、およびそれらに付随するActionSpec。
- 拡張の評価は通常のbuild Actionではなく、plan構築側の評価であり、[`Build`相当のability](../language-rules/typed-unison-rules.md)の範囲内で行う。つまり、確定済みのArtifactのJSONの内容を読み、targetを構築する操作を、`Build`の許可する操作に含める。評価自体は外部の未宣言の状態(時刻、network、host file)に依存しない。
- 読めるのは、拡張点の入力として宣言したArtifactの内容に限る。任意のfileやstorageを読む操作は許さない。
- 読もうとするArtifactが未確定の間、その読み取りに依存する評価は、Artifactが確定するまで待つ。待っている間も、依存しない他の部分の評価とActionの実行は進めてよい。
- JSONの検証と共通表現への正規化は、[外部rule processのJSON](../language-rules/external-rule-process.md)と同様に、言語依存adapterが行う。
- 生成されたsource treeのimport解析のように、JSON以外の内容から情報を得る必要がある場合は、解析をActionとして構成し、その結果をJSONのArtifactとして出力させる。

拡張を使う場合、その入力となるArtifactを生成するActionと、拡張結果に依存するtargetとの間の依存は、拡張が評価される前にgraph上で宣言されていなければならない。

## 不変条件

1. **追加のみ**。拡張は、確定済みの部分(target定義、dependency edge、Provider、ActionSpec、宣言output)を変更・削除しない。実行を開始したActionの入力と宣言outputも変更しない。
2. **決定性**。拡張結果は、入力Artifactの内容digestと拡張の定義・configurationから決まる。同じ入力からは同じ追加が得られ、digestを鍵にcacheできる。拡張の入力を生成するActionが決定的であること(同じ入力から同じ出力digestを得ること)は、rule作者の責務である。build systemはこれを実行時に検証しない。
3. **確定結果の固定**。一度確定した拡張結果(入力Artifactのdigest)は固定され、覆さない。入力Artifactを生成したActionを再実行するのは、固定した結果が失われた場合(storageからの消失など)に限る。再実行で固定済みとは異なるdigestが得られても、build systemは検出せず、errorにもしない。得られた出力をそのまま使い、確定済みの拡張結果は変更しない。この場合の不整合は、決定性の違反としてrule作者の責任とする。決定性の確認は、reproducibility確認の実験(例: [Hermitによる検証](../determinism/hermit.md))に限る。
4. **検証**。追加分にも通常のgraph検証(label重複、未定義dependency、cycle、出力衝突、adapterの属性検証)を適用する。追加分と確定済みの部分の間のcycleや出力衝突も検査する。追加分を検証できるまで、その追加分に依存するActionを開始しない。検証に失敗した場合は、拡張の起点target、入力Artifactを含むerrorとする。
5. **連鎖の禁止**。拡張で追加されるtarget、Action、Providerは、さらなる拡張点を持てない。拡張点を持てるのは、拡張の評価前から存在するtargetだけである。したがって拡張は一段で終了する。
6. **拡張待ちの区別**。拡張の結果に依存する部分と、拡張前に確定できる部分を区別できなければならない。拡張前に確定できるActionは、拡張を待たずに開始できる。
7. **入力サイズ**。拡張の入力として読むJSON一つのサイズは100MB以下とする。超える場合はerrorとする。

## Providerの型と値

拡張の結果に依存するProviderでも、その**型**(`Target<P>`の`P`)は拡張前に静的に決まる。**値**は拡張が評価された後に確定する。

- 型だけで決まる処理(型検査、Providerの受け渡しの構成)は、拡張を待たずに行える。
- Providerの値を参照する評価は、拡張の評価後に行う。その評価を含むtargetは、拡張に依存するtargetとして扱う。

## 入力にできる情報

拡張の入力にできるのはArtifactの**内容**に限る。Actionのexit status、stdout / stderr、実行metadata、test結果は入力にしない。これらを使いたい場合は、Artifactとして明示的に出力させる。

## 他のspecとの関係

- Action出力をgraphに反映する唯一の経路は、この動的拡張である。拡張を経ない、暗黙のtarget追加やProvider再計算は行わない。
- 確定の単位とActionの開始条件は[graph freezing](graph-freezing.md)、metadataの区分は[metadata](../model/metadata.md)、schedulingは[execution scheduling](../execution/scheduling.md)に従う。
- 拡張結果のcacheは[instantiation cache](../caching/instantiation-cache.md)で扱う。

## 未決事項

- 拡張の起点の宣言と、Artifactの内容を読む操作の具体的な型signature。ただし拡張点は、拡張前から存在するtargetだけが持つ。型signatureはdesignで決める。
- 将来、拡張の連鎖(拡張で追加されたtarget自身が拡張点を持つこと)が必要になった場合の扱い。許す場合は、上限と終了検出が必要になる。
- 100MB以下のJSONを超える規模のArtifactTreeを扱う場合の方法。
- 拡張を評価するprocessと、worker側との責務分担。
