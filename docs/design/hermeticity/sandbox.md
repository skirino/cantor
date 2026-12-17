# sandboxの実装形(macOS、Linux)

対応するspec: [入力隔離](../../spec/hermeticity/input-isolation.md)、[network取得](../../spec/hermeticity/network-fetch.md)、[入力の保護](../../spec/execution/action-semantics.md#入力の保護と書き込み可能な場所)。実装: `src/60_worker.u`。仮置きであり、確定ではない。

## 方式

workerは、Actionのcommandを、`/usr/bin/sandbox-exec -f <profile>`の下で実行する。profileは、Actionごとに作り、実行後に削除する。`sandbox-exec`は、非推奨とされているが、macOS 26で動作を確認した。`sandbox-exec`が無く、`/usr/bin/bwrap`がある環境(Linux)では、下の「Linux」の方式で実行する。どちらも無い環境では、isolationなしで実行する。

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

## Linux(bubblewrap)

実装: `src/60_worker.u`(`cantor.bwrap.args`)、`scripts/linux-worker/`。workerは、Actionのcommandを、`/usr/bin/bwrap`の下で実行する。

```text
bwrap --die-with-parent --unshare-pid --unshare-ipc --unshare-uts [--unshare-net]
      --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/lib /lib --symlink usr/lib64 /lib64
      --ro-bind /etc /etc --dev /dev --proc /proc --tmpfs /tmp
      --bind <sandbox> <sandbox> --ro-bind <入力> <入力>...  --chdir <sandbox> --  /usr/bin/env -i ... <argv>
```

- Actionが見るのは、新しいrootで、OSのdirectory(`/usr`、`/etc`)が読み取り専用、sandboxが書き込み可、入力が読み取り専用、private な`/tmp`、`/dev`、`/proc`である。workerのstoreも、他のActionのsandboxも、見えない(macOSと違い、列挙した「禁止するdirectory」ではなく、見せるものだけを許可する)。
- networkは、policyが偽なら、network namespaceが空になる(loopbackだけ)。Actionごとに隔離されるため、macOSのloopbackのportの衝突は、無い。
- `--die-with-parent`とpid namespaceにより、workerが取り消し・時間切れでActionを止めると、Actionが作った子processも止まる。
- sandboxのdirectoryは、macOSと違い、workerによらず、同じpathにできる(mount namespace)が、今は、storeの中のpathのままである。

### macOSの上のLinux worker(container)

- platformは、**Linux arm64**(Apple siliconのcontainerでnativeに動く)。emulationしたx86_64は、Linux x86_64として扱わない([対応platform](../../spec/execution/platform.md))。
- 2つのimage: **base**(`cantor-linux-base:current`: digestで固定したDebian + bubblewrap + ucm。image idが基盤の環境の識別子で、platform idとAction keyに入る)と、**worker**(`cantor-linux-worker:current`: baseに、Linux用の`cantor-worker`を足したもの)。`scripts/linux-worker/build.sh`で作る。workerの実行形式は、開発用のcodebaseから、container内のUCM(Linux版)で`bundle`する(codebaseは、tarの流しこみで渡す)。
- build toolは、`--platform linux-arm64`のとき、worker(`docker run --rm --init --privileged -v <store>:<store> --add-host host.docker.internal:host-gateway ... /cantor/cantor-worker`)を、`-j N`個起動する。`--privileged`が要るのは、worker内でbubblewrapがnamespaceを作るためである(workerは信頼するprocessで、Actionは、その内側のbubblewrapで隔離される)。brokerは、macOS側の127.0.0.1で待ち、containerは、`host.docker.internal`で接続する。
- **storeは、home directory(の下)に置く**。colimaが、VMと共有するのは、homeだけである(`/private/tmp`などは、共有されず、containerの中でだけ見える)。そのため、storeがcontainerから見えるかを、起動前に確認し、見えなければ、`CANTOR_STORE`の指定を促すerrorにする。
- 確認: `scripts/linux-worker/test.sh`は、tree、mode、worker、sandboxのunit testを、Linuxで実行する(treeの固定のdigestは、macOSと同じ)。e2e `hello-linux`は、`CANTOR_E2E_LINUX=1`で実行する。

## 既知の制限

- **Linuxのsandboxは、macOS上のcontainerのworkerだけで確認した**(Linux arm64)。Linux x86_64のhostでの確認は、していない。
- **macOSでは、`TMPDIR`のpathが、workerごとに異なる**。macOSには、mount namespaceが無く、sandboxのdirectoryを、固定のpathにできない。specの「workerによらず同じpath」は、macOSでは満たせない。出力にpathが混入するtoolは、再現性を損なう。
- **macOSでは、network空間を隔離できない**。loopbackのportは、同時に動くActionの間で共有される。
- 読み取りの禁止は、列挙したdirectoryの下に限る。それ以外(たとえば`/var`、`/etc`、`/Applications`)の読み取りは、禁止していない。基盤の環境(OSが提供するもの)の範囲は、まだ厳密に定義していない。
- `sandbox-exec`は、非推奨である。将来のmacOSで使えなくなる恐れがある。後継の調査: [spike](../../development/spikes/macos-sandbox-successors.md)(今は、使える後継が無いため、継続する)。
