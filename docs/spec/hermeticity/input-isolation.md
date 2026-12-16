# Action入力と実行環境の隔離

## 目的とscope

Actionおよび外部discovery processへ入るtoolchain、file、environment、network等を宣言・制御するための規約を定義する。

## 要件・制約

隔離の水準は、意図しない副作用と未宣言の入力を防ぐことである。悪意のあるActionの封じ込めは求めない([脅威モデル](spec.md))。

build system側の規約として、少なくとも次を維持する。これらは通常のbuild Actionと、[target discovery](../planning/target-discovery.md)の外部processの双方に適用する。discoveryだけを緩める規約は設けない。

- **toolchainのpin**: compiler、tool、外部環境をActionの明示的な入力にし、workerやhostにたまたま導入された版へ暗黙に依存しない。
- **container imageのdigest固定**: containerを使う場合、imageをtagの可変状態だけで選ばずdigestで固定する。imageは、[基盤の環境](../execution/platform.md#基盤の環境)にあたり、その識別子がAction keyに入る。
- **environment variableのallowlist**: host / broker / workerのenvironmentをそのままActionへ引き渡さず、渡す変数を明示する。
- **暗黙のworking tree入力の禁止**: host working tree全体を暗黙の入力にせず、source / config / dependencyをArtifactとして宣言し、入力rootから提供する。discoveryでは、読むsource / configのsnapshotが入力にあたる。sourceがArtifactになる条件と一貫性は[sourceのArtifact化とsource snapshot](../artifacts/source-artifacts.md)に従う。
- **network取得の専用Actionとlockfile**: dependency等のnetwork取得を専用Actionとlockfileで管理し、任意のbuild Actionからの未宣言取得を前提にしない。通常のActionはnetworkにアクセスできない。詳細は[network取得とtoolchainの入手](network-fetch.md)に従う。
- **worker固有のpathの排除**: build system / workerは、worker固有のpath(一時領域のpath、worker上のcache位置)をActionに見せない。一時領域は、workerによらず同じpathとして見える([Actionが見る環境](#actionが見る環境))。
  - hostname、時刻、userなどが生成物に混入することは、build systemは防がない。出力がこれらに依存しないことは、rule作者の責務とする。厳密に確認したい場合は、[Hermit](../determinism/spec.md)を使う。

[Hermit等の選択的deterministic / chaos実行](../determinism/spec.md)も、この一覧の代替ではない。全Actionへの一律適用を前提にしない。

## Actionが見る環境

Actionに渡す環境変数と、sandboxの標準の状態は、次のとおりとする。

- 環境変数は、[configurationの設定値](../execution/platform.md#configurationの構成)で明示的に指定したものと、最小限の固定の変数に限る。固定の変数は、`TMPDIR`(Actionの一時領域を指す、workerによらず同じ値)と、`HOME`(一時領域の中のdirectory)などである。固定する変数の一覧は[design](../../design/execution/action-spec.md)で決める。
- `PATH`は、既定では設定しない。toolは、宣言した入力のpathで指定する。
- 時刻、timezone、locale、user、hostnameをbuild systemが固定することは、初期は求めない。出力がこれらに依存しないことは、rule作者の責務とする。決定性を厳密に確認したいActionには、[Hermit](../determinism/spec.md)を使う。
- 上の固定の変数のうち、出力に影響するものは、[Action key](../caching/action-cache-identity.md)に入る環境の一部として扱う。

## ActionSpecとworkerの責務

[ActionSpec](../execution/action-semantics.md)(実行時に入力を内容digestへ解決したもの)が持つcommand argv、input root digest、宣言output、environment / cwd、platform / worker requirements、tool identity、execution policyを、workerが宣言どおり構成する必要がある。宣言だけで自動的に遮断されるとは扱わず、worker / container / OS sandboxの実装で検証する。

- build tool / workerの型定義の配布と、Action内のcompiler / test processの入力制御を別に確認する。
- 共有diskやlocal cacheの最適化が、未宣言のhost file / stateを入力にする経路にならないようにする。
- local workerもbuild toolのmemoryやUCM codebaseへ暗黙にaccessしない。
- network専用Actionが作ったArtifactTreeはmanifest等も含めて後続Actionの入力となるが、その内容をgraphやProviderに反映する場合は[動的graph拡張](../planning/dynamic-graph.md)に従う。
- [Action identity / cache](../caching/action-cache-identity.md)には、実行政策やtoolchain等の必要な差を反映する。

- discoveryはActionの出力を入力にしない一方、tool、environmentはActionと同じ規約で宣言し、discovery cacheのkeyに反映する。読むsource / configは、[読み取り集合](../planning/target-discovery.md)として記録し、cacheの再利用判定に使う。discoveryは、build toolと同じmachineのlocalで動かし([discoveryのtoolの入手と実行環境](../planning/target-discovery.md#discoveryのtoolの入手と実行環境))、この規約を満たす。

## 検証対象

toolchain pin、入力tree、environment、cwd、container digestを違反なく構成できるか、network / filesystem / host stateを遮断できるか、worker path / cache stateがoutput digestやstdout / stderrへ混入しないかを確認する。
