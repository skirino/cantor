# コマンドと終了状態(実装形)

対応するspec: [利用者向けのコマンド](../../spec/execution/commands.md)、[buildの成果物と結果の報告](../../spec/execution/build-results.md)。実装: `src/99_cli.u`、`scripts/cantor-launcher.sh`。仮置きであり、確定ではない。

## コマンド

```text
cantor build [-k|--keep-going] <//package:name>...
cantor version
```

- 複数のtargetを指定できる。依存のclosureを、まとめて、依存の順に作る。
- 既定では、最初の失敗で止まる。`-k`(`--keep-going`)では、依存しない部分を続行し、失敗したtargetに依存するtargetは`[skipped]`にする。
- 進行は、targetごとに、`[ran]`、`[cached]`、`[failed]`、`[skipped]`で、標準出力へ出す。失敗の内容(command、exit status、stdout、stderr)は、標準エラー出力へ`error: ...`で出す。

## 終了状態

| 値 | 意味 |
| --- | --- |
| 0 | 成功 |
| 1 | build失敗(Actionの失敗、`BUILD.u`のerrorなどのplan構築中のerror) |
| 2 | 利用者の指定の誤り(引数、未知のoption、不正なlabel、未定義のtarget、`BUILD.u`が無いpackage) |
| 3 | testの失敗(`test`の実装後) |
| 4 | 中断(signalで終了した場合) |

- 利用者の指定の誤りは、`cantor.UserError`の型のfailureで表す(`cantor.failUser`)。それ以外の失敗は、build失敗として扱う。

## launcher

Unisonのruntimeは、processの終了状態を指定できない(未捕捉の例外は、常に1で終わる)。そのため、`cantor`は、薄いshellのlauncher(`scripts/cantor-launcher.sh`)で、本体(`cantor-bin`)を包む。

- 本体は、終了状態を、環境変数`CANTOR_EXIT_FILE`が指すfileへ書く。launcherは、そのfileを読み、同じ値で終了する。
- fileが書かれなかった場合(signalでの終了、または異常終了)は、signalによる終了(128より大きい状態)なら4、それ以外は、本体の終了状態をそのまま返す。
- 開発では、`scripts/dev.sh build`が、`.cantor-dev/bin/cantor`(launcher)と`cantor-bin`を作る。

## 未実装

- 中断(Ctrl-C)のときに、実行中のActionの取り消しを試みること。
- `test`と、その終了状態3。
