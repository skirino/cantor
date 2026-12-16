# network取得とtoolchainの入手

## 目的とscope

通常のActionがnetworkにアクセスできない前提で、外部依存(toolchain、package、環境など)を取得するActionの規約を定義する。

## 原則

- Actionの実行環境(sandbox)は、通常はnetworkにアクセスできない。
- networkへのアクセスを許可するかどうかは、`ActionSpec`の**network access policy**として宣言する。許可するActionでは、network接続を許可した設定のsandboxで実行する。
- 「networkにアクセスできない」は、外部への接続の遮断を指す。**loopback(同じmachineの中の通信)は、network access policyによらず使える**。testが、同じmachine内でserverとclientを立ち上げられるようにするためである。
- Actionごとにnetwork空間を隔離できるplatformでは、隔離する。隔離できないplatform(macOS)では、同時に動く複数のActionが同じportを使おうとして衝突しうる。これは既知の制限である([対応platform](../execution/platform.md))。portの衝突を避けること(空きportを選ぶなど)は、rule作者の責務とする。
- network access policyは**Action keyに含める**。network許可の有無が異なるActionを同一視しない。
- 外部依存の取得は、network取得を宣言した専用のActionで行う。任意のActionからの未宣言の取得は前提にしない。

## 取得Actionの二つの形

次の二つの形をどちらも認める。

**(a) 組み込みの取得Action**
- URLと、取得するarchiveのchecksumをデータとして指定する。workerが自身のcodeで取得し、checksumを検証する。不一致の場合はActionを失敗させる。
- checksumの対象は、ダウンロードしたarchiveそのものである。利用者が取得設定を書くために、archiveを事前に展開する必要はない。
- 取得結果は、archiveをArtifactとして出力する。archiveの展開は、networkを使わない通常のActionで行える。

**(b) networkを許可した汎用command**
- 外部tool(例: `uv sync`)がnetworkから取得する。完全性は、lockfileのhash等、toolまたはruleの仕組みが保証する。
- build systemは、出力全体のchecksumを事前には要求せず、出力を検証しない。完全性と再現性は、rule作者の責務とする。外部Python環境([外部Python環境のArtifactTree](../artifacts/external-dependencies.md))がこの形にあたる。

## toolchainの入手

toolchainは、取得Actionの出力(Artifactまたは展開後のArtifactTree)として得て、それを後続Actionの明示的な入力に宣言する。これにより、toolchainのpinが入力のdigestとして表れる。

toolchainの入手の仕組み(toolの版の管理、取得、展開を担うtool)を使ってよい。その場合、次を満たす。

- **版の固定**: toolの版を固定できる。固定は、repositoryの再現可能な入力として扱う。
- **複数platformでの同一性**: 対応platform(macOS arm64、Linux x86_64)の両方で、同じtoolを同じ版で得られる。
- **完全性の検証**: 取得する各fileのchecksumが固定されており、取得時に検証される。checksumを固定・検証できない入手(版だけを固定する、ソースからのbuildや任意のscriptの実行を伴う、など)は、toolchainの入手には使わない。
- **cache**: 入手の結果は、ArtifactTreeとして出力し、Action Cacheに保存する。後続のActionには、宣言した入力として渡す。workerに事前にinstallされた状態に依存しない。
- **入手の仕組み自体の入手**: 入手の仕組みを実行する最初のtoolは、展開を必要としない形式(単一のbinaryなど)、または基盤の環境([対応platform](../execution/platform.md#基盤の環境))が提供するもので得られる。循環してはならない。

この入手は、上の(b)の形(networkを許可した汎用command)で行ってよい。上の完全性の検証は、この場合も満たさなければならない。具体的な仕組みの候補は[design](../../design/hermeticity/toolchain.md)を参照する。

## cache

取得Actionの結果は、他のActionと同様にAction keyで[Action Cache](../caching/action-cache-identity.md)に保存する。**取得元が消えても、cacheにhitすればその結果を利用できる。**

## 未決事項

- network許可の粒度(全面許可か、接続先の制限か)。
- 取得に必要な認証情報(private registryなど)の渡し方。環境変数のallowlistとの関係。現時点では、秘密情報を環境変数の設定値に指定してはならない。環境変数の値は、ActionSpecとAction keyに入り、共有のobject storageに保存されるためである。想定される用途は、private registryの認証や、GitHubのAPIのrate limitを避けるtokenなど、取得Action(network許可)に限る。利用者向けの文書で、秘密情報を入力に含めないよう注意する。仕組みは、必要になった時点で設ける。
- proxy、mirror、取得の並列数や速度制限の扱い。
