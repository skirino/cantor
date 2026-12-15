# sourceのArtifact化とsource snapshot

## 目的とscope

repositoryのsource file(手書きのsource、設定file、lockfileなど)が、どのようにArtifactとしてActionの入力になるか、およびbuild中のsourceの一貫性を定義する。

## sourceのArtifact化

- Artifactになるsource fileは、**build定義(`BUILD.u`など)で使用すると宣言したもの**に限る。build定義がfileを宣言して、はじめてそのfileの内容がArtifact(内容digestを持つ入力)になる。
- 宣言されていないfileは、Actionの入力に含まれない。host working tree全体を暗黙の入力にはしない([入力隔離](../hermeticity/input-isolation.md))。
- build定義やconfig、lockfileなど、plan構築(target instantiation、discovery)が読むfileも、同じsource snapshotから読む。これらは、宣言によってActionの入力になるArtifactとは別に、plan構築の入力として扱う。

## source snapshot

**一回のbuildが観測するsource / configの内容は、一貫していなければならない。** すなわち、一回のbuildが読むすべてのfile(build定義、config、lockfile、Artifactになるsource)の内容は、単一の時点のsource treeのものと等価でなければならない。build中にsourceが編集されても、同じbuildの中で、編集前後の内容が混在してはならない。

- この一貫性は、discovery cacheやinstantiation cacheの入力であるsource / config snapshotにも適用される。discoveryが読むfileは[読み取り集合](../planning/target-discovery.md)として記録され、cacheの再利用判定に使われる。
- snapshotの取得は、repository全域の走査を必要としてはならない。要求targetの依存closureに必要なfileだけを、遅延して読めること([lazy evaluation](../planning/lazy-evaluation.md))と両立させる。
- 一貫性の実現方法(開始時点の内容の固定、読み取り時の検証など)は未決であり、別に検討する。

## 未決事項

- 一貫性の実現方法と、build中の編集を今回のbuildに反映しない(次のbuildで反映する)か、検出して失敗とするか。
- globやdirectory列挙によるfile集合の宣言を認めるか。認める場合、列挙結果もsource snapshotの一部として扱い、cache keyに反映する必要がある。
- 除外のrule(`.gitignore`相当)、symlink、実行権限、fileのmetadataの扱い。
