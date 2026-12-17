# sourceのArtifact化とsource snapshot

## 目的とscope

repositoryのsource file(手書きのsource、設定file、lockfileなど)が、どのようにArtifactとしてActionの入力になるか、およびbuild中のsourceの一貫性を定義する。

## sourceのArtifact化

- Artifactになるsource fileは、**build定義(`BUILD.u`など)で使用すると宣言したもの**に限る。build定義がfileを宣言して、はじめてそのfileの内容がArtifact(内容digestを持つ入力)になる。
- 宣言されていないfileは、Actionの入力に含まれない。host working tree全体を暗黙の入力にはしない([入力隔離](../hermeticity/input-isolation.md))。
- build定義やconfig、lockfileなど、plan構築(target instantiation、discovery)が読むfileも、同じsource snapshotから読む。これらは、宣言によってActionの入力になるArtifactとは別に、plan構築の入力として扱う。

## 宣言できるpath

- 宣言できるのは、**repositoryの中のfile**に限る。絶対pathや、repositoryの外へ出るpath(`../`で外へ出るものなど)は、errorとする。
- 他のpackageのdirectoryにあるfileも、repositoryの中なら宣言できる。package境界によるfileの参照の制限は、初期は設けない([依存の制限](../model/target.md#依存の制限visibility)と同じ方針とする)。
- 同じfileを、複数のtargetが宣言してよい。Actionの入力は読み取り専用であり([入力の保護](../execution/action-semantics.md#入力の保護と書き込み可能な場所))、衝突しない。
- 宣言したfileがsymlinkなら、その先の内容を使う。directoryの中のsymlinkは、そのままの形(link先の文字列)で保つ(相対pathで、そのdirectoryの外へ出ないものに限る)。詳細は[design](../../design/execution/action-spec.md)。

## globとdirectoryの列挙

globは、**directoryを列挙して、見つかったfileを宣言する**形で認める。専用のglobの仕組みは設けない。

- 列挙は、`Build` abilityの操作として行う([typed rule](../language-rules/typed-unison-rules.md))。列挙の結果は、[読み取り集合](../planning/target-discovery.md)に記録され、新しいfileの追加で、instantiationのcacheが無効になる。
- 列挙の結果は、**UTF-8のbyte順にsortして返す**。file systemが返す順序によらず、platform(macOS、Linux)で同じ順序になる。
- 列挙の対象から除外するfile(`.gitignore`相当)は、未決事項とする。

## source snapshot

**一回のbuildが観測するsource / configの内容は、一貫していなければならない。** すなわち、一回のbuildが読むすべてのfile(build定義、config、lockfile、Artifactになるsource)の内容は、単一の時点のsource treeのものと等価でなければならない。build中にsourceが編集されても、同じbuildの中で、編集前後の内容が混在してはならない。

- この一貫性は、discovery cacheやinstantiation cacheの入力であるsource / config snapshotにも適用される。discoveryが読むfileは[読み取り集合](../planning/target-discovery.md)として記録され、cacheの再利用判定に使われる。
- snapshotの取得は、repository全域の走査を必要としてはならない。要求targetの依存closureに必要なfileだけを、遅延して読めること([lazy evaluation](../planning/lazy-evaluation.md))と両立させる。
- 一貫性の実現方法(開始時点の内容の固定、読み取り時の検証など)は未決であり、別に検討する。

## 未決事項

- 一貫性の実現方法と、build中の編集を今回のbuildに反映しない(次のbuildで反映する)か、検出して失敗とするか。
- 列挙の対象から除外するrule(`.gitignore`相当)。
