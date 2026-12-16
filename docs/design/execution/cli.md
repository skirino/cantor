# コマンドと終了状態(実装形)

対応するspec: [利用者向けのコマンド](../../spec/execution/commands.md)、[buildの成果物と結果の報告](../../spec/execution/build-results.md)。実装: `src/99_cli.u`、`scripts/cantor-launcher.sh`。仮置きであり、確定ではない。

## コマンド

```text
cantor build [-k|--keep-going] <//package:name>...
cantor test  [-k|--keep-going] <//package:name>...
cantor query targets [//package] | deps <label> | rdeps <label> | show <label> | validate
cantor version
```

- 複数のtargetを指定できる。依存のclosureを、まとめて、依存の順に作る。
- 既定では、最初の失敗で止まる。`-k`(`--keep-going`)では、依存しない部分を続行し、失敗したtargetに依存するtargetは`[skipped]`にする。
- 進行は、targetごとに、`[ran]`、`[cached]`、`[failed]`、`[skipped]`で、標準出力へ出す。失敗の内容(command、exit status、stdout、stderr)は、標準エラー出力へ`error: ...`で出す。

## query

[read-only query](../../spec/planning/graph-validation.md)である。Actionを実行せず、workerも起動しない。`BUILD.u`は、通常と同じ経路でcompile・読み込みする(plan側のcacheは使う)。frontendの状態行は、標準エラー出力へ出す。

| query | 内容 |
| --- | --- |
| `targets [//package]` | repository全体(または、そのpackage)のtargetのlabelを、並べる |
| `deps <label>` | 推移的な依存のlabel(そのtarget自身を除く) |
| `rdeps <label>` | repository全体で、そのtargetに(推移的に)依存するtarget |
| `show <label>` | target(依存、command、入力、出力、既定の出力、testの有無)の内容 |
| `validate` | repository全体の静的な検証。問題があれば、終了状態1 |

`validate`が検出する問題: 未定義の依存、依存ではないtargetの出力を入力にしている、存在しない出力の参照、同じ入力のpathに異なるArtifactを置く、sandboxの外へ出るpath、同じ出力の二重の宣言、依存のcycle。`BUILD.u`の読み込みに失敗したpackage(型error、package違いのtarget、重複したlabel)も、報告する(他のpackageは続行する)。全域のqueryは、`BUILD.u`のあるdirectoryを走査して、packageを見つける(`.`で始まるdirectoryと`cantor-out`は除く)。

動的拡張は、まだ無いため、queryの結果が部分的になる場合の表示は、未実装である。

## 並行実行

- targetごとに、taskを作る。taskは、依存するtargetの完了を待ち、完了したら、Actionを実行する(cache hitなら、実行しない)。依存のないtargetは、同時に実行される。同時に動くActionの数は、worker(`-j N`)の数で決まる(brokerのqueueで、待つ)。
- 進行の行は、**完了した順ではなく、依存の順**(closureの順)に出す。終わった先頭の部分から、順に出す。そのため、出力は、実行の速さによらず、決まった順になる。
- 既定(最初の失敗で止まる)では、最初の失敗の後、新しいActionを開始しない。すでに実行中のActionは、終わるまで待つ。開始されなかったtargetは、報告しない(`NotStarted`)。
- 同じbuildの中では、**同じAction keyのActionは、一回だけ**実行する。先に要求したtargetが実行し、他のtargetは、その結果を待って、`[cached]`として報告する。失敗も共有する。

## オプション

- `-k`、`--keep-going`: 上記。
- `--cache=rw|ro|off`: Action Cacheの使い方。`rw`(既定)は、読み書き。`ro`は、読むだけで、Action Cacheへ書かない。`off`は、読まず、書かない。`off`では、使い捨てのscratchのstore(`<store>/scratch/`の下)を使い、終了時に削除するため、既存のcacheを、読まず、変えない。plan側のcache(`BUILD.u`のbundle)は、対象外である。`ro`でも、出力のblobは、CASへ書く(Action間の受け渡しに要るため)。[cacheの使い方](../../spec/caching/cache-usage.md)
- `-j N`、`--jobs N`: 起動するworkerの数(既定は1)。brokerとworkerは、子processとして起動する([broker](../distribution/broker.md))。
- `--platform <platform>`: 対象platform(`macos-arm64`、`linux-x86_64`)。既定は、設定fileの`platform`、なければ、このmachineのplatform。対応しないplatform、または、そのplatformのworkerが無い場合(今は、このmachineのplatform以外)は、利用者の指定の誤りである。
- `--env NAME=VALUE`: configurationの設定値(`[env]`)を、実行ごとに指定する。
- `--show-output`: buildしたtargetのActionの、stdoutとstderrを、標準エラー出力へ出す(cache hitの場合も同じ)。既定では、成功したActionの出力は、表示しない。

## 設定fileとrepositoryのroot

- repositoryのrootは、`cantor.toml`があるdirectoryのうち、現在のdirectoryに最も近い祖先(自身を含む)である。無ければ、利用者の指定の誤りである。commandは、rootの中のどのdirectoryからでも実行できる。`:name`のlabelは、現在のdirectoryのpackage(rootからの相対path)を基準にする。
- `cantor.toml`(repo設定)と`cantor.user.toml`(利用者・machine設定。任意、commitしない)を読む。形式は、TOMLの小さな部分集合である: 注釈(`#`)、`platform = "..."`、`cache = "rw|ro|off"`、`[env]`の表(`NAME = "value"`)。優先順位は、repo設定、利用者設定、command lineの順に、後のものが上書きする。
- 設定値は、`cantor.Configuration`として、`BUILD.u`の`targets`に渡される。`BUILD.u`は、`targets : cantor.Configuration -> [cantor.TargetSpec]`を定義し、`cantor.Configuration.platform`と`cantor.Configuration.setting`で読む。ActionのplatformはConfigurationから決まる(`BUILD.u`に書いたplatformは、上書きされる)。
- `BUILD.u`のbundleは、関数(`targets`)と、その依存するcodeを含む。build toolは、`Code.cache_`で読み込み、configurationを適用する。bundleのcache keyに、configurationは入らない(configurationごとに作り直さない)。

## ActionのlogとtestのLog

- buildしたtargetごとに、Actionのstdoutとstderrを、`cantor-out/<package>/<name>/action.log`へ書く(成功したAction、cache hitの場合も)。失敗したActionの出力は、常に、`error:`に含めて出す。

## test

- `TargetSpec`の5番目の欄(`Optional TestInfo`)が、test情報である。`TestInfo`は、testを実行するActionの宣言(`ActionSpec`)を持つ。exit statusが0なら、成功とする。入力に、そのtarget自身の出力(`OutputRef`)を使える。
- `cantor test <label>...`は、指定したtargetをbuildした後、testのActionを実行する。test情報の無いtargetを指定すると、利用者の指定の誤り(終了状態2)になる。
- 指定したtestは、1つが失敗しても、すべて実行する。buildは、既定では最初の失敗で止まる。`-k`では、buildに失敗したtargetのtestは、`[not run]`になる。
- testのActionは、他のActionと同じ規則で、成功したものだけがcacheされる。cache hitは、`[passed]  <label> (cached)`と示す。
- 結果の行: `[passed]`、`[FAILED]`、`[not run]`。logは、`cantor-out/<package>/<name>/test.log`に書き、失敗したtestは、そのlogを、標準エラー出力にも出す。
- 終了状態: buildの失敗があれば1、そうでなくtestの失敗があれば3、すべて成功なら0。

## 終了状態

| 値 | 意味 |
| --- | --- |
| 0 | 成功 |
| 1 | build失敗(Actionの失敗、`BUILD.u`のerrorなどのplan構築中のerror) |
| 2 | 利用者の指定の誤り(引数、未知のoption、不正なlabel、未定義のtarget、`BUILD.u`が無いpackage) |
| 3 | testの失敗(buildは成功し、testが失敗した) |
| 4 | 中断(signalで終了した場合) |

- 利用者の指定の誤りは、`cantor.UserError`の型のfailureで表す(`cantor.failUser`)。それ以外の失敗は、build失敗として扱う。

## launcher

Unisonのruntimeは、processの終了状態を指定できない(未捕捉の例外は、常に1で終わる)。そのため、`cantor`は、薄いshellのlauncher(`scripts/cantor-launcher.sh`)で、本体(`cantor-bin`)を包む。

- 本体は、終了状態を、環境変数`CANTOR_EXIT_FILE`が指すfileへ書く。launcherは、そのfileを読み、同じ値で終了する。
- fileが書かれなかった場合(signalでの終了、または異常終了)は、signalによる終了(128より大きい状態)なら4、それ以外は、本体の終了状態をそのまま返す。
- 開発では、`scripts/dev.sh build`が、`.cantor-dev/bin/cantor`(launcher)と`cantor-bin`を作る。

## 未実装

- 中断(Ctrl-C)のときに、実行中のActionの取り消しを試みること。
- `//...`のようなtargetの集合の指定(`test //...`で、test情報を持つtargetだけを選ぶ)。patternの解釈が要る。
- testごとのtimeoutの上書きや、sharding。
