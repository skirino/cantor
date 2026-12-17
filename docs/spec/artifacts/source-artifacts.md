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
- **repositoryの外を指すsymlink**は、errorとする(読もうとしたfile、列挙しようとしたdirectory、入力のdirectoryの中、のいずれでも)。その先の内容は、repositoryのsnapshotの一部ではないためである。repositoryの中を指すsymlinkは、辿ってよい。

## globとdirectoryの列挙

globは、**directoryを列挙して、見つかったfileを宣言する**形で認める。専用のglobの仕組みは設けない。

- 列挙は、`Build` abilityの操作として行う([typed rule](../language-rules/typed-unison-rules.md))。列挙の結果は、[読み取り集合](../planning/target-discovery.md)に記録され、新しいfileの追加で、instantiationのcacheが無効になる。
- 列挙の結果は、**UTF-8のbyte順にsortして返す**。file systemが返す順序によらず、platform(macOS、Linux)で同じ順序になる。
- 列挙の結果に含めない名前は、`.`で始まる名前と、`cantor-out`である。`.gitignore`は解釈しない。それ以外の除外は、`BUILD.u`が、fileの内容(`.gitignore`を含む)を読んで、自分で行う。

## source snapshot

**一回のbuildが観測するsource / configの内容は、一貫していなければならない。** すなわち、一回のbuildが読むすべてのfile(build定義、config、lockfile、Artifactになるsource)の内容は、単一の時点のsource treeのものと等価でなければならない。build中にsourceが編集されても、同じbuildの中で、編集前後の内容が混在してはならない。

- この一貫性は、discovery cacheやinstantiation cacheの入力であるsource / config snapshotにも適用される。discoveryが読むfileは[読み取り集合](../planning/target-discovery.md)として記録され、cacheの再利用判定に使われる。
- snapshotの取得は、repository全域の走査を必要としてはならない。要求targetの依存closureに必要なfileだけを、遅延して読めること([lazy evaluation](../planning/lazy-evaluation.md))と両立させる。
- 一貫性は、**編集の検出**で保つ。buildは、読んだsource(Actionの入力にしたfile、directory)と、build定義、設定fileの内容を、開始から終了まで、記録しておく。終了時に、記録した内容と違うものがあれば、そのbuildは失敗とし、「buildし直す」ことを示す。編集の前後の内容が混ざった結果を、成功として返さない。開始時点の内容の複製は、作らない(repositoryの全域の走査と複製を、必要としないため)。

## 未決事項

- build中の編集を、検出して失敗とするのではなく、今回のbuildに反映しない(開始時点の内容を使う)方式への拡張。必要になった時点で、検討する。
