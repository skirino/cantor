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

## 出力の属性とdigest(未決)

実行権限、symlink、mtimeなど、出力fileの属性のうちdigestへ含めるものと、その正規化の方法は未決である。specは[出力の検証](../../spec/execution/action-semantics.md)で、宣言した出力が無ければ失敗、宣言していない出力は回収しない、とだけ定めている。

## ArtifactTreeの部分pathの表現(未決)

[ArtifactTreeの部分path](../../spec/artifacts/artifact-tree.md#artifacttreeの部分path)の型の形と、digestへの解決方法(tree manifestからの部分path抽出など)は未決である。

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

仮置きであり、確定ではない。digestに入れるfileの属性のうち、**実行bit(ownerのx)だけ**を扱う。symlink、時刻、その他のmodeは、未決である。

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
- **未対応**: symlinkは、エラーにする。空のdirectoryは、manifestに入らない(消える)。directoryのmodeと時刻は、扱わない。treeの部分path(一部のfileだけを入力にする)は、未実装(cantor-8mr)。
