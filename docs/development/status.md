# 実装の現状

非規範的な記録。specは、意図された振る舞いの正本であり、実装の状態は、ここと、bdのissueで追跡する。更新は、区切りごとに行う。

## 動くもの(`scripts/ci.sh`で確認)

| 領域 | 内容 | 主な実装 |
| --- | --- | --- |
| build / test / query | `cantor build|test|query`。複数のtarget、`-k`、`--cache=rw|ro|off`、`--show-output`、`--platform`、`--env`、`-j` | `src/99_cli.u` |
| `BUILD.u` | `TargetSpec`を直接組み立てる。`targets : Configuration -> [TargetSpec]`。UCMがcompileし、bundleとして読み込む(`Code.cache_`)。bundleはcacheされる | `src/85_frontend.u` |
| 設定 | `cantor.toml`、`cantor.user.toml`(TOMLの部分集合)。repoのroot探索、相対label | `src/45_settings.u`、`src/86_platform.u` |
| engine | 依存の順の並行実行、同じAction keyは一回、進行は依存の順、fail-fast / keep-going | `src/80_engine.u` |
| Action key / cache | 正規の符号化、成功だけをcache、先勝ち、出力が欠けたentryはmiss | `src/30_actionkey.u`、`src/50_store.u` |
| 実行 | broker(TCP)、worker(platform idで登録)、local pool、sandbox(macOS: sandbox-exec、Linux: bubblewrap)。macOS上のcontainerでLinux arm64のworker。workerの喪失で再実行(最大3回)、lease、中断でActionを止める | `src/60_worker.u`、`src/62_broker.u` |
| test | test情報、cache、log、終了状態3 | `src/82_testrun.u` |
| file mode | 実行bitを、入力、出力、Action keyで保つ | `src/20_digest.u`、`src/60_worker.u` |
| network取得とtoolchain | networkを許可した取得Action(checksum検証)。Rustのtoolchainを取得して、hello worldをbuildして実行する(遅いe2e) | `src/88_fetch.u`、`e2e/rust-hello/` |
| ArtifactTree | directoryの出力と入力(sourceのdirectoryを含む)。manifestをCASに置く。tree内の相対symlinkを保つ。部分path(`OutputRef l "out/sub"`)を入力にできる | `src/52_tree.u`、`src/54_acache.u` |
| query | `targets`、`deps`、`rdeps`、`show`、`validate`(read-only) | `src/87_query.u` |
| source snapshot | build中のsource、`BUILD.u`、`cantor.toml`の編集を、終了時に検出して失敗にする。repositoryの外を指すsymlinkはerror | `src/80_engine.u`、`src/99_cli.u`、[設計](../design/build-sources/source-snapshot.md) |
| rule libraryの固定 | `cantor.toml`の`[libs]`(Shareのrelease → namespaceのhash)。compileの前に、installと照合 | `src/45_settings.u`、`src/85_frontend.u`、[設計](../design/build-sources/rule-libraries.md) |
| discovery | `BUILD.u`は、`cantor.Build`(`readFile`、`listDir`)で、repoのfileとdirectoryを読める。読み取り集合を記録し、変化でinstantiationを無効にする | `src/11_build.u`、`src/46_buildrun.u` |
| 動的graph拡張 | `BUILD.u`の任意の`expansions`。anchorのoutputの内容から、targetを追加する(追加のみ、一段、同じpackage) | `src/81_expand.u`、[設計](../design/language-rules/dynamic-expansion.md) |

## 未実装(specにあるが、まだ無い)

優先度の高い順。bdのissueに対応する。

- **組み込みの取得Action、mise**: 取得は、curlとshasumのActionで実現した。workerが検証する形と、miseの調査は、残っている。
- 動的graph拡張の制限: 静的に宣言したtargetは、追加されたtargetに依存できない。拡張結果の個別cacheは無い。
- Linux x86_64のhostでの確認。`scripts/ci.sh`でのLinuxのtest(dockerとimageが前提のため、手動)。
- **target pattern**(`//...`)、label文法の確定(cantor-ya4)。

## 簡略化していること

- `BUILD.u`のbundleは、定義のclosureのhashではなく、`BUILD.u`とlibraryのsourceの内容で、cacheのkeyを作る。
- frontendのcodebaseは、開発用のcodebaseを流用する(利用者の環境での用意の仕方は未決)。
- sandboxは、macOSの`sandbox-exec`と、Linuxのbubblewrap(macOS上のcontainerの中だけで確認)である。`TMPDIR`のpathは、workerごとに異なる。
- brokerの認証とremote endpointは、無い。workerの能力は、platform id(platform + 基盤の環境)とprotocol versionだけを申告する。

## 開発の勘所

[開発の手順](dev-workflow.md)を参照する。Unisonの落とし穴(structural typeの衝突、UCMが読み込んだfileを書き換える、bufferingとdeadlock、構文の制約)は、`bd remember`の`unison-pitfalls`に記録してある。
