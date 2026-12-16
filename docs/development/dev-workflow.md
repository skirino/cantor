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
| `scripts/dev.sh reset` | codebaseを削除して、作り直す。 |

- UCMは、`mise.toml`で版を固定している。`ucm`が`PATH`に無ければ、`mise exec -- ucm`を使う。
- 環境変数`CANTOR_DEV`で、`.cantor-dev/`の場所を変えられる。

## 規則

- testは、`cantor.tests.<名前> : '{IO, Exception} [Result]`の形で書く。名前が`cantor.tests.`で始まる定義が、自動で実行される。
- entry pointは、`cantor.main`(build tool)と、`cantor.worker.main`(worker)とする。
- codebaseから、削除された定義は、`sync`では消えない。きれいな状態にしたいときは、`reset`する。
