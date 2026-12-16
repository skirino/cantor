# sandboxの実装形(macOS)

対応するspec: [入力隔離](../../spec/hermeticity/input-isolation.md)、[network取得](../../spec/hermeticity/network-fetch.md)、[入力の保護](../../spec/execution/action-semantics.md#入力の保護と書き込み可能な場所)。実装: `src/60_worker.u`。仮置きであり、確定ではない。

## 方式

workerは、Actionのcommandを、`/usr/bin/sandbox-exec -f <profile>`の下で実行する。profileは、Actionごとに作り、実行後に削除する。`sandbox-exec`は、非推奨とされているが、macOS 26で動作を確認した。`sandbox-exec`が無い環境では、isolationなしで実行する(Linuxは、未実装)。

```text
/bin/sh -c 'cd <sandbox>; exec "$@"' sh <sandbox> /usr/bin/sandbox-exec -f <profile> /usr/bin/env -i <宣言した環境変数> <argv...>
```

- 先に`cd`するのは、sandboxの外で行うためである。sandbox内で`cd`すると、起動時のcwd(workerのcwd、読み取りを禁止したdirectoryの下)が取れず、shellが警告を出す。

## profile

```text
(version 1)
(allow default)
(deny file-write*)
(allow file-write* (subpath <sandbox>) /dev/null など)
(deny file-read-data (subpath "/Users") "/private/tmp" "/private/var/folders" "/opt" "/usr/local" "/Volumes")
(allow file-read-data (subpath <sandbox>))
(deny file-write* (subpath <入力のpath>))         ; 入力ごと
(deny network*)                                    ; network access policyが偽のとき
(allow network* (remote ip "localhost:*") (local ip "localhost:*"))
```

- 書き込みは、sandboxのdirectoryの中だけで、入力のfileには書けない(変更、削除、renameも)。
- 未宣言のhost fileの読み取りは、利用者のdata、temp、`/opt`、`/usr/local`、volumeの下で禁止する。OSが提供する`/usr`、`/bin`、`/System`、`/Library`は、基盤の環境として読める。`file-read-metadata`は許す(path解決のため)。
- networkは、既定で外部へ接続できず、loopbackは使える。Actionのnetwork policyが真なら、制限しない。
- 固定の環境変数: `TMPDIR`と`HOME`を、sandboxのdirectoryの中(`.tmp`、`.home`)に置く。`PATH`は、設定しない。
- 実行形式のpathや、sandboxのdirectoryは、canonical path(`pwd -P`)で書く(macOSの一時directoryはsymlinkを経由するため)。

## 既知の制限

- **Linuxは未実装**。container(基盤のimageをdigestで固定)の実現方式は、まだ決めていない。
- **`TMPDIR`のpathが、workerごとに異なる**。macOSには、mount namespaceが無く、sandboxのdirectoryを、固定のpathにできない。specの「workerによらず同じpath」は、満たせない。出力にpathが混入するtoolは、再現性を損なう。
- **macOSでは、network空間を隔離できない**。loopbackのportは、同時に動くActionの間で共有される。
- 読み取りの禁止は、列挙したdirectoryの下に限る。それ以外(たとえば`/var`、`/etc`、`/Applications`)の読み取りは、禁止していない。基盤の環境(OSが提供するもの)の範囲は、まだ厳密に定義していない。
- `sandbox-exec`は、非推奨である。将来のmacOSで使えなくなる恐れがある。
