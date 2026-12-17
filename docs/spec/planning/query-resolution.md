# Query解決

## 目的とscope

queryまたはtarget patternを、評価すべきtargetと必要なpackageへ解決する手順を定義する。

ここでは`//app:test`のような外部labelを扱う。各labelをどの`.u`ファイル、Unison definition、外部discovery recipeへ対応させるかは、[source layout](../build-sources/source-layout.md)で定義する。

## repositoryのrootとlabel

- repositoryのrootは、[repo設定](../build-sources/settings.md)のfileがある、最も近い祖先のdirectoryである。コマンドは、rootの中のどのdirectoryからでも実行できる。rootが見つからなければ、errorとする。
- labelは、`//`で始まる場合は、rootからの形である。`:`で始まる場合は、コマンドを実行した場所のpackageを基準にする。
- labelの文法は次のとおり。

```text
label   = "//" package ":" name
package = ""  |  segment ("/" segment)*       "" はrepositoryのroot(`//:name`)
segment = 先頭が英数字か`_`、続きが英数字、`_`、`.`、`-`。ただし`cantor-out`は不可
name    = 先頭が英数字か`_`、続きが英数字、`_`、`.`、`+`、`-`
```

  空のsegment、`.`、`..`、先頭が`.`のsegment、空のname、空白、`*`は、errorとする。`:`で始まる相対labelは、コマンドを実行したpackageを基準にする(rootで実行すれば`//:name`)。
- packageは、repositoryのrootからの相対pathで識別する。packageは入れ子にできる(`//a`と`//a/b`は別のpackage)。入れ子のpackageは、外側のpackageに属するsourceを妨げない。
- **target pattern**は、build / testの引数に書ける。
  - `//...`は、すべてのpackageのtargetである。`//a/b/...`は、package `a/b`とその下のすべてのpackageのtargetである。`//a/b:all`は、package `a/b`のすべてのtargetである(`:all`は、現在のpackageの`:all`)。
  - `build`は、patternに合うtargetをすべてbuildする。`test`は、そのうちtestを持つものだけを実行する。patternに合うtargetがなければ、使い方のerrorとする。
  - `all`は、patternのために予約された名前であり、target名にできない。
  - patternは、明示的に全域(またはsubtree)を対象とするqueryであり、対象のpackageをすべてloadしてよい。
- 文法に反するlabelは、build / test / queryを始める前に、使い方のerrorとする。

## 要求

通常のquery解決を、repository全域のtarget registryを先に作る処理へ依存させてはならない。repo共通設定([設定file](../build-sources/settings.md))は必要な範囲で読めるが、rootの設定ファイルが全packageをimportする構造は通常のbuildの必須経路にしない。

queryで指定されたtargetを特定した後、その評価やdiscoveryから得た明示的な依存を再帰的にたどる。依存先が別のsubtreeにある場合にはそのpackageも必要であり、lazy evaluationとは一つの物理directoryだけを読むことを意味しない。

```text
query //app:test
  ↓
repo共通設定と外部labelを解決
  ↓
対象package / build definition / discovery recipeを特定
  ↓
必要なtargetをinstantiation
  ↓
評価結果から次に必要な依存を発見
```

`build //...`、repository全体の検査など、明示的に全域を対象とするqueryでは、対象範囲全域のload / discovery / 評価を行ってよい。これは通常のsingle target buildの動作を変更する理由にはならない。

## 実装上の選択

小規模PoCでは、中央のUnison source群を事前に一つのUCM projectへ取り込み、labelを定義名へ変換して選択評価できる。この方式はgraphのlazy評価を検証できるが、初回のsource取り込みまで必要packageだけに限定する仕組みとは別である。

## 未決事項

- 外部labelからUnison definitionへのmapping(designが定める`BUILD.u`方式は、[ucm-runtime](../../design/build-sources/ucm-runtime.md))。`query`でのtarget pattern
- packageごとのmultiple source / discovery recipeを許可する場合の探索順
- 明示的なdiscoveryを含むqueryにおいて、全target列挙を遅延させるAPI
- `select`、cross compilation、configurationをqueryとtarget instantiationのどこに表現するか。初期は、利用者が明示した、または既定で決まる単一のconfigurationに限定する([configurationの選択](../execution/platform.md))。platformごとにtargetの定義を分岐する`select`は初期は設けない。configurationは対象platformを含み、クロスコンパイルは扱わない([対応platform](../execution/platform.md))。
