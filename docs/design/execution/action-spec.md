# ActionSpec / ActionResult の構成

対応する spec: [Action semanticsとREAPIとの境界](../../spec/execution/action-semantics.md)

満たす要件: 外部実行と Action Cache のために、local / remote で共通の Action 表現を持つ。

```text
ActionSpec
  command argv
  input root digest
  declared output paths / ArtifactTree
  environment / cwd
  platform / worker requirements
  network access policy
  timeout
  executor / tool identity
  execution / cache policy

ActionResult
  exit status
  output digests
  stdout / stderr reference
  execution metadata
```

## 未整理の論点

- spec では、plan 時の `ActionSpec`(入力は Artifact 参照)と、実行時に入力を digest へ解決した値(Action key と Action object の元)を区別する。これらを別の型・名前にするか、同じ型の状態違いにするか決める。
- [汎用 Action と Provider の API 形](../model/provider-and-action.md)の `ActionSpec` の field 列挙との統合。
- 「Action IR」「Action object」との関係の整理。

## 出力の属性とdigest(決定)

digestへ含める属性と、その正規化は、次のとおり。

| 属性 | digestに | 扱い |
| --- | --- | --- |
| 内容 | 含める | |
| 実行bit(ownerのx) | 含める | 下の「fileの実行bit」 |
| symlink(tree内) | 含める | 下の「ArtifactTree」。相対pathで、tree内に留まるものだけ。 |
| mtime、atime、owner、group | 含めない | 復元時は、復元した時刻になる。 |
| 実行bit以外のmode | 含めない | 復元時は、fileは`0644`/`0755`相当(umaskに依らない)にしたい(今は実行bitだけを設定する)。 |
| 空のdirectory、directoryのmode | 含めない | 空のdirectoryは、消える。 |
| 宣言した出力そのものがsymlink | errorとする | 内容を辿って回収するのではなく、拒否する。 |

specは[出力の検証](../../spec/execution/action-semantics.md)で、宣言した出力が無ければ失敗、宣言していない出力は回収しない、とだけ定めている。

## ArtifactTreeの部分pathの表現(実装形)

専用の型は設けず、`OutputRef label path`の`path`を、宣言した出力(tree)の中へ延ばして書く(例: 出力`out`のtreeの中の`lib/a.txt`は`OutputRef l "out/lib/a.txt"`)。

- **解決**: 宣言した出力そのものでなければ、treeの出力のうち、`<出力>/`で始まるものを探し、その中のpathとして、manifestから取り出す(`cantor.tree.subpath`、`src/52_tree.u`)。fileなら、そのfileのdigest(実行bitを含む)。directoryなら、その下のfileだけのtree(pathは、そのdirectoryからの相対)のdigest。
- Action keyには、その部分のdigestだけが入る。treeの中の無関係なfileが変わっても、keyは変わらない(e2e `hello-subpaths`)。
- 無ければ、そのActionは失敗する(cacheしない)。symlink単体は入力にできない。部分の下のsymlinkが、その部分の外を指すときは、errorとする。
- 生成Actionへの実行時依存は、tree全体を入力にする場合と同じである(依存は`deps`に宣言する)。

## sandbox内のpathの表現(未決)

[sandbox内の入力と出力のpath](../../spec/execution/action-semantics.md#sandbox内の入力と出力のpath)の具体形は未決である。生成された出力の名前空間の接頭辞、targetとoutput名からのpathの組み立て、入力を(path, Artifact)の組で宣言する型の形を決める。Bazelでは、生成された出力が`bazel-out/<configuration>/bin/<package>/<name>`に置かれる。toolchainがsandbox内の任意のpathで動くか(relocatable)は[toolchainの入手](../hermeticity/toolchain.md)で確認する。

## 入力の保護の実現(未決)

[入力の保護](../../spec/execution/action-semantics.md#入力の保護と書き込み可能な場所)の実現方法は未決である。read-onlyのmount、copy-on-write、書き込み時のcopyなどを、platform(Linux、macOS)ごとに比較する。

## 固定する環境変数の一覧(未決)

[Actionが見る環境](../../spec/hermeticity/input-isolation.md#actionが見る環境)で固定する変数の一覧(`TMPDIR`、`HOME`など)と、その値を決める。

## pathの大文字・小文字とUnicode(未決)

[pathとlabelの規則](../../spec/artifacts/paths.md)の実現方法は未決である。大文字・小文字だけが異なるpathの衝突の検出と、macOSでUnicodeの正規化の形式が変わったpathを元の形へ戻す方法を決める。

## 最初の縦の一本での実装形(`src/10_types.u`、`src/30_actionkey.u`)

最初の縦の一本の実装で、次の形を採った。仮置きであり、確定ではない。

- processやstorageの境界を越える型(`Digest`、`ActionSpec`、`ResolvedAction`、`ActionResult`など)は、`structural type`とする。hashが、構造だけで決まり、別のcodebaseでも同じ宣言でdecodeできる(調査: [Unisonの機能](../../development/spikes/unison-capabilities.md))。1つのprocessの中だけで使う型(`Label`、`Store`など)は、`unique type`とする。
- **注意**: `structural type`は、構造が同じなら、**名前が違っても同じ型**(同じhash)になる。たとえば、`Text`を1つ包むだけの型は、すべて同じ型である。区別したい型を`structural`にすると、型の取り違えを検出できず、UCMも、2つを区別できない。実際に、`Label`と`Store`が同じ型になり、UCMが、読み込んだ`src/80_engine.u`を書き換えて、消してしまった。
- `ActionSpec`は、argv、入力(sandbox内のpathと、Artifactの参照)、宣言した出力のpath、環境変数、platform、network、timeoutを持つ。入力の参照は、sourceのpath、または、labelと出力名である。
- `ResolvedAction`(Action object)は、入力が内容のdigestに解決されたものである。Action protocol versionを持つ。
- Action keyは、`ResolvedAction`から、timeoutを除いた材料を、正規の形で並べ、SHA-256を取ったものである。正規の形は、固定の順序で並べた、長さ付きの欄である。入力はsandbox内のpath、出力はpath、環境変数は名前で、sortする。natは8 byteのbig-endianとする。
- `TargetSpec`は、label、依存のlabel、Action、既定の出力のpath(標準の公開情報)を持つ。1つのtargetは、1つのActionを持つ。

## fileの実行bit(実装形)

fileの属性のうち、**実行bit(ownerのx)**を、digestに入れる。時刻とその他のmodeは入れない(上の表)。

- **fileのdigest**は、内容のdigest(32 byte)に、実行bitがあるときだけ、1 byteの印を足したものである。CASは、内容だけをkeyにする(同じ内容は、modeによらず、1つのblob)。modeは、digestとともに運ばれる(入力、出力、Action key)。そのため、modeを変えると、そのfileを入力にするActionのkeyが変わる。
- workerは、入力を配置するとき、実行bitのあるdigestなら、実行権限を付ける。出力を回収するとき、実際のfileの実行bitを見て、印を付ける。
- sourceのfileも、実際の実行bitを見る。利用者の手元へ取り出す出力(`cantor-out/`)にも、実行bitを復元する。
- `cantor.Digest.executable`、`isExecutable`、`content`が、操作である(`src/20_digest.u`)。

## ArtifactTree(directory)の実装形

仮置きであり、確定ではない。実装: `src/52_tree.u`、`src/54_acache.u`。

- **出力**: 宣言した出力のpathが、実行後にdirectoryなら、treeとして回収する。fileなら、これまでどおり。
- **tree digest**: manifest(相対pathの順に並べた、(path, fileのdigest)の一覧。実行bitを含む)のdigestに、treeの印(`2`)を付けたもの。manifestは、CASに、blobとして保存する。同じfileの集合は、同じdigestになる。fileの内容か、実行bitが違えば、digestも違う。
- **入力**: 入力のdigestがtreeなら、workerは、manifestからfileを復元して、そのpathに置く。sourceのdirectory(`SourceRef`が指す先がdirectory)も、treeとして扱う。入力のtreeは、読み取り専用である(sandboxが、そのpathへの書き込みを禁止する)。
- **cache**: 結果が参照するtreeのfileが、1つでもCASに無ければ、cacheの結果は、missになる。
- **取り出し**: 利用者の手元(`cantor-out/`)には、directoryとして復元する。
- **symlink**: tree内のsymlinkは、manifestの項目になる。digestは、link先の文字列(CASのblob)に、symlinkの印(`3`)を付けたもの。link先は、相対pathで、tree(のroot)の外へ出てはならない(`..`で、rootより上へ上がるものと、絶対pathは、errorとする)。存在しない先を指してもよい(dangling)。復元は、同じ文字列で`ln -s`する。directoryへのsymlinkは、辿らずに、symlinkとして扱う。toolchainのtree(例: Rustのarchive)が、symlinkを含むことがあるため。
- **未対応**: 空のdirectoryは、manifestに入らない(消える)。directoryのmodeと時刻は、扱わない。
