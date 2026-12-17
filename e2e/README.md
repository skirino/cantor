# e2e: 実際にbuildさせるtest

実際の実行形式(`cantor`、`cantor-worker`)を、通常のfileとして置いたfileの木に対して実行し、結果を照合する。`scripts/e2e.sh`で実行する。

```text
scripts/e2e.sh              すべてのcaseを実行する
scripts/e2e.sh hello-basic  指定したcaseだけを実行する
UPDATE=1 scripts/e2e.sh     expect.outを、実際の出力で書き直す(差分を必ず確認する)
```

## 構成

```text
e2e/<case>/                      1つのcase。実行ごとに、空のwork directoryを作る
  env                            任意。caseの全stepで設定する環境変数(`NAME=VALUE`を1行に1つ。`$HOME`と`$RUN_ID`は展開する)。`CANTOR_STORE`を設定したときは、caseの後に、その場所を削除する
  requires                       任意。必要なもの(1行に1つ)。満たさなければ、caseを飛ばす。command名、`env:NAME`(環境変数が設定されている)、`url:URL`(到達できる)
  <NN-step>/                     step。名前の順に実行する。同じwork directoryを使い続ける
    remove                       任意。stepの前に、work directoryから削除するpath(1行に1つ、相対path)。`tree/`のcopyより先に行う
    tree/...                     stepの前に、work directoryへ重ねてcopyするfile(追加と上書き)
    command                      `cantor`に渡す引数(1行)
    cwd                          任意。実行するdirectory(work directoryからの相対path。既定は`.`)
    expect.out                   期待するstdout(完全一致)
    expect.err                   任意。stderrに含まれなければならない行(部分一致)
    expect.err-not               任意。stderrに含まれてはならない行(部分一致)
    expect.absent                任意。work directoryに存在してはならないpath(1行に1つ)
    expect.exit                  任意。期待する終了状態(既定は0)
    expect.files/...             任意。work directoryに、同じpathで、同じ内容で存在しなければならないfile
```

- `expect.out`の`$WORK`は、work directoryを表す(実行ごとに変わる値を、固定するため)。
- stepで、`tree/`に置いたfileは、前のstepのfileを上書きする。これで、「入力を編集して、もう一度buildする」を表す。fileの削除は、`remove`に書く。
- gitは空のdirectoryを管理しない。空のfileが必要なら、内容のあるfileにする。

## caseの追加

1. `e2e/<新しいcase>/01-<名前>/`を作り、`tree/`と`command`を置く。
2. `UPDATE=1 scripts/e2e.sh <新しいcase>`で、`expect.out`を作る。
3. 作られた`expect.out`が、意図した結果であることを、目で確認してから、commitする。

## caseの一覧

| case | 内容 |
| --- | --- |
| `hello-basic` | 最初のbuild(`BUILD.u`をUCMでcompile)、cache hit(bundleのcacheも)、入力の編集で再実行、無関係なsourceの編集で再実行なし、未定義のtarget |
| `hello-edit-build` | `BUILD.u`の編集: 無関係なtargetの定義を変えても、他のtargetは再実行されない。targetの定義を変えると、そのtargetだけが再実行される |
| `hello-cross-package` | package(`BUILD.u`)をまたぐ依存。依存先のpackageも読み込まれ、sourceの編集で両方が再実行される |
| `hello-trees` | directoryの出力(tree)、treeと、sourceのdirectoryを入力にする、directory内のfileの編集 |
| `hello-packages` | 入れ子のpackage、rootのpackage(`//:name`)、入れ子のpackageからの相対label、不正なlabel |
| `hello-patterns` | `//...`、`//pkg/...`、`:all`。testはtestを持つtargetだけを実行する。合うtargetがなければerror |
| `hello-symlinks` | tree内の相対symlinkが保たれる。treeの外へ出るsymlinkと、symlinkの出力はerror |
| `hello-subpaths` | treeの一部(file)を入力にする。treeの無関係な部分の変更では、消費側がcachedのまま。無い部分pathはerror |
| `hello-snapshot` | repository内のsymlinkは辿る。repositoryの外を指すsymlinkはerror |
| `libs-pin` | `cantor.toml`の`[libs]`(Shareのreleaseとnamespaceのhash)。hashの不一致と、releaseでない指定は、compileの前にerror(Shareへのnetworkが必要) |
| `hello-linux` | `--platform linux-arm64`で、macOS上のcontainerのworkerが実行する。OSは読み取り専用、worker自身のfileは見えない、networkはloopbackだけ(`CANTOR_E2E_LINUX`と、`scripts/linux-worker/build.sh`で作ったimageが必要) |
| `hello-discovery` | BUILD.uが`cantor.Build`でdirectoryを読み、targetを生成する。入力の追加、編集、削除(`remove`)で、instantiationが無効になる |
| `hello-expansion` | 生成されたfileの内容から、拡張点がtargetを追加する。定義されていないlabelの要求は、拡張後に判定される |
| `hello-modes` | 実行bit(sourceの実行bit、toolが作った実行形式、modeの変更でkeyが変わる) |
| `rust-hello` | (遅い。`CANTOR_E2E_SLOW=1`と、network)Rustのtoolchainを取得して、hello worldをbuildして実行する |
| `hello-build-errors` | `BUILD.u`が無い、`BUILD.u`の型エラー(UCMのerror)、別のpackageのtargetを定義している、未定義のtarget |
