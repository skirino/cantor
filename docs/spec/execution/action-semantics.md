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
