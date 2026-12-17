# network取得とtoolchainの実装形

対応するspec: [network取得とtoolchainの入手](../../spec/hermeticity/network-fetch.md)。実装: `src/88_fetch.u`、`e2e/rust-hello/`。仮置きであり、確定ではない。

## 取得のAction

`cantor.fetch.spec url sha256 file platform`は、network policyを許可した`ActionSpec`を作る。commandは、`curl`でfileを取得し、`shasum -a 256 -c`で、固定したchecksumを検証する。checksumが一致しなければ、Actionは失敗し、そのfileは、入力にならない。

- specの(b)(networkを許可した汎用command)の形である。specの(a)(workerが取得とchecksumの検証をする、組み込みの取得Action)は、実装していない。checksumの検証は、Actionの中の`shasum`が行う。
- 結果は、他のActionと同じAction Cacheに入る。cache hitなら、取得元が消えても、使える。
- url、checksum、file名に、英数字と`:/._-+`以外が含まれる場合は、shellへ渡さず、明確なmessageで失敗するActionにする(`BUILD.u`の評価は純粋で、error出力ができないため)。
- networkは、このActionにだけ許可する(sandboxは、network policyが真のときだけ、外部への接続を許す)。

## toolchain(Rust)

`e2e/rust-hello/`が、Rust 1.100.1(aarch64-apple-darwin)の、toolchainの取得から、hello worldの実行までを、通しで確認する。

```text
//rust:rustc-archive   fetch(url + sha256)         → rustc.tar.xz
//rust:std-archive     fetch(url + sha256)         → std.tar.xz
//rust:toolchain       tar xf + install.sh          → toolchain/ (tree)
//rust:hello           ./toolchain/bin/rustc main.rs → hello (実行形式)。testは、実行して出力を確認する
```

- 版とchecksumは、`BUILD.u`に固定する(`channel-rust-stable.toml`から得た値)。
- `rustc`のlinkに使う`cc`などは、OSのもの(基盤の環境)で、`PATH=/usr/bin:/bin`を、Actionの環境変数として宣言して渡す。
- 取得するarchiveは、約80MBである。この確認は、遅く、networkが要るため、既定のe2eでは飛ばす(`CANTOR_E2E_SLOW=1 scripts/e2e.sh rust-hello`で実行する)。

## 未実装

- workerが検証する、組み込みの取得Action(specの(a))。archiveの展開を、取得Actionとは別のActionで行う規則は、使っている(`//rust:toolchain`)。
- mise(designの候補)による、toolchainの取得。直接のarchiveの固定で、足りた。miseのrelocatableの確認(cantor-5a3)は、別に残る。
- Linuxのplatform。認証情報が要る取得。
