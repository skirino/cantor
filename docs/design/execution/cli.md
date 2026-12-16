# コマンドと終了状態(実装形)

対応するspec: [利用者向けのコマンド](../../spec/execution/commands.md)、[buildの成果物と結果の報告](../../spec/execution/build-results.md)。実装: `src/99_cli.u`、`scripts/cantor-launcher.sh`。仮置きであり、確定ではない。

## コマンド

```text
cantor build [-k|--keep-going] <//package:name>...
cantor test  [-k|--keep-going] <//package:name>...
cantor version
```

- 複数のtargetを指定できる。依存のclosureを、まとめて、依存の順に作る。
- 既定では、最初の失敗で止まる。`-k`(`--keep-going`)では、依存しない部分を続行し、失敗したtargetに依存するtargetは`[skipped]`にする。
- 進行は、targetごとに、`[ran]`、`[cached]`、`[failed]`、`[skipped]`で、標準出力へ出す。失敗の内容(command、exit status、stdout、stderr)は、標準エラー出力へ`error: ...`で出す。

## オプション

- `-k`、`--keep-going`: 上記。
- `--cache=rw|ro|off`: Action Cacheの使い方。`rw`(既定)は、読み書き。`ro`は、読むだけで、Action Cacheへ書かない。`off`は、読まず、書かない。`off`では、使い捨てのscratchのstore(`<store>/scratch/`の下)を使い、終了時に削除するため、既存のcacheを、読まず、変えない。plan側のcache(`BUILD.u`のbundle)は、対象外である。`ro`でも、出力のblobは、CASへ書く(Action間の受け渡しに要るため)。[cacheの使い方](../../spec/caching/cache-usage.md)
- `--show-output`: buildしたtargetのActionの、stdoutとstderrを、標準エラー出力へ出す(cache hitの場合も同じ)。既定では、成功したActionの出力は、表示しない。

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
