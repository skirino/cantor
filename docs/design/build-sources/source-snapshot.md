# source snapshot の実現: design

対応する spec: [source artifact](../../spec/artifacts/source-artifacts.md#source-snapshot)

満たす要件: 一回のbuildが観測する source / config の内容が、一貫していること。repository の全域の走査や複製を必要としないこと。

## 実装形(`src/80_engine.u`、`src/99_cli.u`)

- **source の入力**: engine は、Action の入力を解決するとき(`resolveRecording`)、`SourceRef` のたびに、取った digest を、(path, digest)として記録する。buildの終了時に、記録した各 path の内容の digest を取り直して、違うもの(または、無くなったもの)があれば、`source changed during the build: <path> (build again)`で失敗する。
- **build 定義と設定**: CLI は、build が読み込んだ`BUILD.u`と`cantor.toml`の digest を、読み込みの直後に記録し、終了時に取り直す。違えば、`error: <path> changed during the build (build again)`を出して、終了状態を失敗にする。
- **`BUILD.u`の読み取り**(`Build` ability): 読み取り集合に記録され、instantiation の cache の再利用の判定に使う([R11](../../development/status.md))。build の途中の編集は、次の build で検出される。
- **repository の外を指す symlink**: `cantor.repo.requireInside`が、`readlink -f`で、実体の path を求め、repository の root の下かを調べる。`SourceRef`の入力、`readFile`、`listDir`で行う。
- **列挙**: `.`で始まる名前と`cantor-out`を除き、byte 順に整列する(`cantor.build.listing`)。`.gitignore`は解釈しない。

## 限界

- 検出は、build の終了時である。編集された後の内容で作った Action の結果が、cache に入ることはある(入力の digest が、その時点の内容を表すため、cache の正しさは保たれる)。失敗した build の後の再実行は、cache を使う。
- `BUILD.u`が、`readFile`で読んだ内容の、build 中の編集の検出は、読み取り集合の確認ではなく、`BUILD.u`の内容の確認だけである。
