# Action semanticsとREAPIとの境界

## 目的とscope

local / remoteの外部実行に共通して必要なAction表現と、REAPIを必須としない場合にも維持すべき実行上の意味論を定義する。

## ActionSpec / ActionResult

外部実行とAction Cacheのため、`ActionSpec`は少なくとも次の情報を表現できなければならない: command argv、入力(Artifactへの参照)、宣言された出力pathまたはArtifactTree、environment / cwd、platform / worker requirements、network access policy、timeout、executor / tool identity、execution policy([ExecutionPolicy](../determinism/execution-policy.md))。`ActionResult`は少なくとも、exit status、出力digest、stdout / stderrへの参照、実行metadataを表現できなければならない。

`ActionSpec`の項目のうち、Action keyに入るものと入らないものは[keyに入れる項目](../caching/action-cache-identity.md)で定める。

## plan時の宣言と実行時の解決

`ActionSpec`は、graph確定時に得られる**宣言**である。入力はArtifactへの参照で表し、入力の内容digestは持たない。

Actionを実行する直前に、すべての入力Artifactが確定している(上流のActionが完了、またはcache hitしている)必要がある。このとき入力を内容digestに解決し、input root digestを得る。

- **Action key**は、入力を内容digestに解決した`ActionSpec`のcanonical表現のdigestである。上流Actionの完了後に初めて計算でき、graph確定時には計算しない。
- **Action object**(workerへ渡すデータ)は、解決後の`ActionSpec`を表す。workerが入力を取得できる情報(input root digestなど)を含む。

field構成や型の分け方は[design: ActionSpec / ActionResultの構成](../../design/execution/action-spec.md)を参照する。

Action objectは`ActionSpec`を表すデータであり、関数やcodeを含まない。実行の意味はworker側の実装が与え、その差はAction protocol versionとexecutor / tool identityで表す。

brokerへ渡すのはActionSpec全体のinline payloadではなく、object storage上のAction object referenceとrouting等の制御情報である。`ActionSpec` / `ActionResult`の表現と、brokerの[`BrokerEnvelope`](../distribution/broker-protocol.md)は別の層として扱う。

[Action Cache key](../caching/action-cache-identity.md)は、上記のAction keyであり、長期保存を前提とした安定したcanonical表現を使う。型定義の配布に使うobject referenceやdefinition hashは、長期保存のAction identityと同一視しない。

## timeout

すべてのActionは、timeoutを持つ。ruleがtimeoutを指定しないActionにも、既定のtimeoutを適用する。既定の値は[design](../../design/execution/action-spec.md)で決める。ruleは、Actionごとに既定を上書きできる。

- timeoutに達したActionは、失敗とする。通常の失敗と同じく、[cacheされない](../caching/action-cache-identity.md)。
- timeoutは、[Action keyに入らない](../caching/action-cache-identity.md#keyに入れる項目)。

## sandbox内の入力と出力のpath

Actionの入力は、sandboxの中の決まったpathに置かれる。pathはcommandの引数やtoolの探索に影響し、入力rootのdigestを通じて[Action key](../caching/action-cache-identity.md)にも入る。

- **repositoryのsource file**: repository内の相対pathに置く。
- **他のActionが生成した出力**: そのtargetとoutput名から決まるpathに置く。pathは、targetのlabel由来の名前空間と、ruleが宣言したoutput名で構成する。生成された出力のpathは、sourceのpathとは別の名前空間に置き、sourceと衝突しない。
- **ArtifactTree**: treeのpathに置き、その配下にtreeの内容を置く。
- sandboxのpathに、configurationは含めない。一つのbuildは単一のconfigurationを使うためである。利用者の手元へ取り出す(materializeする)出力の配置先は、[buildの結果](build-results.md)の設計で決める。

同じpathに、異なるArtifactを置こうとした場合は**error**とする。同じpathに同じArtifact(内容が同じもの)を重ねて置くことは、衝突としない。ArtifactTreeとfileが重なる場合(treeの配下のpathに、別のArtifactを置く場合)も、衝突とする。

- pathとArtifactの対応がgraph確定時に分かる場合は、graphの検証([graph検証](../planning/graph-validation.md))でerrorとする。
- ArtifactTreeの内容が確定するまで分からない衝突は、入力を解決するとき(Actionの開始前)にerrorとし、Actionを実行しない。

pathの具体的な書き方(名前空間の接頭辞、output名の規則)は[design](../../design/execution/action-spec.md)で決める。

## 入力の保護と書き込み可能な場所

Actionの入力は、**読み取り専用**として扱う。Actionが入力を書き換えても、CAS、他のActionの入力、Action Cacheに影響してはならない。

- Actionが書き込めるのは、そのActionの一時領域と、宣言した出力のpathに限る。
- 入力のsourceの隣に、中間fileを書こうとするtool(例: `.pyc`の生成)は、一時領域か宣言した出力へ書き込めるように、ruleが構成する。入力の場所への書き込みは、失敗するか、他に影響しない形で隔離される。
- 同じhostで共有diskを使ってcopyを減らす場合([local execution](local-execution.md))も、この保護を損なわない。
- 一時領域は、Actionごとに独立であり、Actionの終了後に破棄される。一時領域の内容は、出力にならない。

実現の方法(read-onlyのmount、copy-on-writeなど)は[design](../../design/execution/action-spec.md)で決める。

## 出力の検証

Actionの実行後、workerは宣言された出力を回収し、ActionResultへ反映する。Bazelと同じ扱いとする。

- **宣言した出力が無い場合**: exit statusが0でも、そのActionは失敗とする。失敗は[cacheされない](../caching/action-cache-identity.md)。報告には、不足している出力のpathを含める。
- **宣言していない出力ができた場合**: 回収しない。ActionResultにも含めず、実行用の一時領域とともに破棄する。後続Actionの入力にはならず、エラーにもしない。
- 宣言された出力がArtifactTreeの場合は、その配下に作られたfile全体を出力とする。

出力するfileの属性(実行権限、symlink、mtimeなど)のうち、digestに含めるものと正規化の方法は、[design](../../design/execution/action-spec.md)で決める。worker固有のpathや時刻が出力digestに混入しないことは、[hermeticity](../hermeticity/input-isolation.md)の検証対象である。

## REAPIを必須としない範囲

REAPI互換は必須としない。Unisonのvalue / 定義の transportを利用した独自protocolを第一候補とし、必要になれば共通Action IRからREAPI adapterを後付けできる形を維持する。

一方、REAPIを使わなくても、次のAction semanticsは必要である。

- Action identityとcache判定
- 入力CASの準備と出力回収
- retry、lease、cancellation、timeout
- worker資源とsandbox
- 結果整合性と異常系の扱い

これらを必要項目として挙げることと、個々のretry条件や結果公開時点を決めることは別である。未決の異常系は[scheduling](scheduling.md)に残す。

## 未検証前提・未決事項

- Action Cache、入力tree、出力回収をこのprotocolで一貫して運用できるかはPoCで確認する。
- worker crash、missing object、deserialize失敗、retry、cancellationは検証対象であるが、細かな処理規約は現時点で確定しない。
- `Remote`等の既存Unison libraryをそのまま使えるか、独自broker向けの薄い実装が必要かは未決である。
