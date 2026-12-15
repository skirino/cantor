# toolchainの入手の実現方式

対応するspec: [network取得とtoolchainの入手](../../spec/hermeticity/network-fetch.md)、[基盤の環境](../../spec/execution/platform.md#基盤の環境)。
満たす要件: 版の固定、複数platformでの同一性、checksumによる完全性の検証、ArtifactTreeとしてのcache。

## 第一候補: mise

[mise](https://mise.jdx.dev/)を、toolchainの入手の仕組みの第一候補とする。cantorがmiseを前提にすると決めたわけではなく、試して評価する。

### 使い方

- network取得を許可した汎用command(specの(b))として、fetch Actionの中で`mise install`を実行する。
- 結果は、installされたtoolのArtifactTreeとして出力し、Action Cacheに保存する。後続のActionには、宣言した入力として渡す。
- keyには、miseの版、toolの版、platform、lockfileの該当部分が入る。
- 版の固定には、miseのlockfile(`mise.lock`)を使う。

### 制限

- lockfileに、URLとchecksumを記録できる入手元だけを使う。調査した範囲では、aqua、github、gitlab、forgejo、http、s3のbackendが、platformごとのURLを記録し、checksumを記録する(取得元が提供するか、miseが計算する)。cargo、go、gem、asdfのbackendは、版だけを記録するため、使わない。
- 対応するすべてのplatform(macOS arm64、Linux x86_64)の分を、lockfileに記録する(`mise lock --platform`)。
- 厳密なモード(`--locked`)で実行し、lockfileに無いtoolの入手を許さない。
- ソースからのbuildや、任意のscriptを実行する入手元(asdfのpluginなど)は使わない。

### 入手の仕組み自体の入手

mise本体は、GitHubのreleaseに、platformごとのbinaryが公開されている。単一のbinaryと、tar.gz / tar.zstのarchiveがある。Linuxには、glibcを必要としない静的なmusl版がある。単一のbinaryなら、展開を必要とせず、built-inの取得Action(checksumを指定して取得)で入手できる。musl版を使えば、Linuxの基盤の環境のglibcの版に依存しない。

### 確認が必要な点

調査で分かった注意点を含む。

- 厳密なモードでも、aquaのbackendは、release情報のためにGitHubのAPIを呼ぶという報告がある。fetch Actionがnetworkを使えること、および、APIの呼び出しが結果に影響しないことを確認する。
- lockfileのchecksumに、実際にfileをdownloadせずに、外部のserviceから得たものがあるという報告がある。そのchecksumは、download後に検証される。この動作で、完全性の検証が足りるか確認する。
- lockfileの更新で、古いplatformのURLとchecksumが残る問題の報告がある(調査した版)。lockfileの更新手順で、すべてのplatformの記録が、新しい版に合っていることを確認する。
- installしたtoolが、sandbox内の任意のpathに置いても動くか(relocatableか)。入手元によっては、絶対pathを埋め込むtoolがある。sandbox内のpathの決め方と合わせて確認する。
- macOSの基盤の環境の識別子の表し方。

参考: [Lockfile (mise.lock)](https://mise.jdx.dev/dev-tools/mise-lock.html)、[Installing mise](https://mise.jdx.dev/installing-mise.html)。
