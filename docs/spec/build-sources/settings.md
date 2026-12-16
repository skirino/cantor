# 設定file

## 目的とscope

「repo共通設定」と、利用者・machineごとの設定を、どのfileから読み、どの順で合わせるかを定義する。

## 二種類のfile

- **repo設定**: repositoryのrootに置き、commitする。repositoryを使う全員で共有する。このfileがあるdirectoryが、[repositoryのroot](../planning/query-resolution.md#repositoryのrootとlabel)である。
- **利用者・machine設定**: 存在すれば読む。commitしない。利用者やmachineごとの値を置く。

二種類だけとし、設定を「結果に影響するもの」と「しないもの」に分ける区別は設けない。どちらのfileにも、同じ種類の設定を書ける。

## 設定の内容

設定の例は次のとおり。

- [configurationの設定値](../execution/platform.md#configurationの構成)の既定(Actionへ渡す環境変数の指定など)
- remote実行のbroker、object storageのendpoint
- cacheの置き場所、並列度などのmachine固有の値
- [cacheの使い方](../caching/cache-usage.md)(読み書き / 読み取り専用 / 使わない)、workerを待つ時間、remote実行を使うかどうか

## cantor-buildの版の固定

repo設定には、必要なcantor-buildの版を記録する。実行したbuild toolの版が、記録と異なる場合は、errorとする。cantor-buildが使うUCMの版は、cantor-buildの版に紐づけて固定し、利用者がUCMの版を意識しなくて済むようにする。

正しい版を自動で入手して実行する仕組み(Bazelのbazeliskのようなもの)は、[design](../../design/build-sources/settings.md)で検討する。

## 優先順位

後のものが前のものを上書きする。

1. repo設定
2. 利用者・machine設定
3. 実行ごとの指定(command line)

## 結果への影響

設定が結果に影響するかどうかを、あらかじめ区別しない。結果は、設定がActionの内容へ反映されるかどうかで決まる。

- 設定値がruleを通じてActionのcommandや環境を変える場合、その内容は通常の規則で[Action key](../caching/action-cache-identity.md)に入る。
- endpointやcacheの置き場所のように、Actionの内容に入らない設定は、keyに入らない。

## 読み込み

- build toolが、buildの開始時に、設定fileを一度読む。build中にfileが編集されても、そのbuildには反映しない。
- ruleからは、設定fileそのものを読めない。設定は、configurationの設定値として、ruleに渡される。
- 設定値の変更が、どのinstantiationの結果を無効にするかは、[instantiation cache](../caching/instantiation-cache.md)の依存追跡の課題とする。設定の一部の変更が、全packageの再評価を招く構造にしてはならない([lazy evaluation](../planning/lazy-evaluation.md))。

## 未決事項

- fileの名前、形式、置き場所。具体形は[design](../../design/build-sources/settings.md)で決める。
- 認証情報(private registryなど)を設定fileに置いてよいか。置く場合の保護([network取得](../hermeticity/network-fetch.md)の未決事項)。
