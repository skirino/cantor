# 開発の手順

cantor-build自身のUnison codeを、開発するときの手順。非規範的な資料。

## 構成

- `src/*.u`: Unisonのsource。**sourceの正本**は、このfileである。file名の順(`00_`、`10_`など)に、読み込まれる。
- `.cantor-dev/`(gitの対象外): 開発用のcodebase(UCMのproject)と、生成物。`src/*.u`から、いつでも作り直せる。
- `scripts/dev.sh`: 開発用のscript。

## コマンド

| コマンド | 内容 |
| --- | --- |
| `scripts/dev.sh setup` | 開発用のcodebaseを作る(`@unison/base`をinstallする)。 |
| `scripts/dev.sh sync` | `src/*.u`を、codebaseに読み込む。 |
| `scripts/dev.sh test` | `sync`した後、`cantor.tests.*`のtestを、すべて実行する。失敗があれば、終了状態が1になる。 |
| `scripts/dev.sh build` | `sync`した後、`ucm bundle`で、実行形式(`.cantor-dev/bin/cantor`、worker)を作る。 |
| `scripts/dev.sh reset` | codebaseを削除して、作り直す。`@unison/base`を入れた雛形(`~/.cache/cantor-build/template-<ucmの版>`、worktree間で共有)をcopyするため、1秒未満で終わる(雛形の初回の作成だけ、networkが必要で、30秒ほどかかる)。雛形を消すと、新しい`@unison/base`を取り直す。 |
| `scripts/ci.sh` | **commitの前に実行する**。untrackedなfileが`src/`と`scripts/`に無いことを確認し、codebaseを`src/*.u`だけから作り直して、testと、e2eを実行する。 |
| `scripts/launcher_test.sh` | launcherの終了状態の対応を、偽の本体で確認する。 |
| `CANTOR_E2E_SLOW=1 scripts/e2e.sh rust-hello` | 遅いe2e(networkで、約80MBを取得する)。toolchainを取得して、Rustのhello worldをbuildして実行する。 |
| `scripts/e2e.sh` | 実行形式(`cantor`、`cantor-worker`)で、`e2e/`の下のcaseを、実際にbuildして照合する。caseは、通常のfileとして置く([e2e/README.md](../../e2e/README.md))。 |

- UCMは、`mise.toml`で版を固定している。`ucm`が`PATH`に無ければ、`mise exec -- ucm`を使う。
- 環境変数`CANTOR_DEV`で、`.cantor-dev/`の場所を変えられる。

## 規則

- testは、`cantor.tests.<名前> : '{IO, Exception} [Result]`の形で書く。名前が`cantor.tests.`で始まる定義が、自動で実行される。
- entry pointは、`cantor.main`(build tool)と、`cantor.worker.main`(worker)とする。
- codebaseから、削除された定義は、`sync`では消えない。きれいな状態にしたいときは、`reset`する(すぐ終わる)。`sync`が失敗して、エラーが、`src/`にない定義や、曖昧な名前(`ambiguous`)に触れているときは、`reset`してから、やり直す。
- `scripts/dev.sh sync`は、`src/*.u`の**複製**を、UCMに読み込ませる。UCMは、読み込んだfileが、codebaseの定義を再定義すると、そのfileを書き換える(消すこともある)ため、`src/`を直接は読み込ませない。
- `structural type`は、構造が同じなら同じ型になる。区別したい型は`unique type`にする([ActionSpecの構成](../design/execution/action-spec.md))。
- **commitの前に、`scripts/ci.sh`を実行する**。codebaseに、以前に読み込んだ定義が残っていると、`src/`からfileが欠けても、testが通ってしまうためである。

## 最初の縦の一本の使い方

```text
export CANTOR_WORKER_BIN=.cantor-dev/bin/cantor-worker
export CANTOR_FRONTEND_CODEBASE=.cantor-dev/codebase   # cantorの定義を持つUCMのcodebase
export CANTOR_LIB_DIR=src                              # cantorのlibraryのsource(bundleのcacheのkeyに使う)
.cantor-dev/bin/cantor build //hello:shout   # launcher。本体は cantor-bin。終了状態は design/execution/cli.md
```

- targetは、各packageの`BUILD.u`に、`TargetSpec`の値を**直接組み立てて**書く。`targets : cantor.Configuration -> [cantor.TargetSpec]`を定義する(configurationの設定を読んで、Actionの内容を変えられる)。repositoryのrootに`cantor.toml`が要る。genruleのようなruleのAPIは、提供しない。例は、`e2e/hello-basic/01-first-build/tree/hello/BUILD.u`。
- `BUILD.u`は、UCMがcompileし、build toolが、bundleとして読み込む。bundleは、`BUILD.u`の内容と、libraryの指紋(`CANTOR_LIB_DIR`のsourceと版)から決まるkeyで、`<store>/frontend/`にcacheされる。
- 実行したdirectoryが、repositoryのrootになる。sourceは、`hello/input.txt`など、そのrootからの相対pathで読む。
- 出力は`cantor-out/<package>/<name>/`、storeは`.cantor/store/`(環境変数`CANTOR_STORE`で変更できる)に置かれる。
- UCMは、`CANTOR_UCM`(既定は`ucm`)で指定する。

## Linuxのworker(macOS上のcontainer)

Apple siliconのmacOSでは、Linux arm64のworkerを、colima(docker)のcontainerで動かせる([sandbox](../design/hermeticity/sandbox.md#macosの上のlinux-workercontainer))。

| 操作 | 内容 |
| --- | --- |
| `scripts/linux-worker/build.sh` | baseのimageと、workerのimageを作る。`src/`を変えたら、もう一度行う。 |
| `scripts/linux-worker/test.sh` | tree、mode、worker、sandboxのunit testを、Linuxのcontainerで実行する。 |
| `CANTOR_E2E_LINUX=1 scripts/e2e.sh hello-linux` | `--platform linux-arm64`でのe2e。storeは、home directoryの下に作る(`e2e/hello-linux/env`)。 |

containerは、使い捨て(`docker run --rm`)で、これらの実行中だけ、`docker ps`に見える。`scripts/ci.sh`は、これらを実行しない(dockerとimageが前提のため)。
