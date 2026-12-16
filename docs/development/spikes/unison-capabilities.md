# Spike: build tool / workerに必要なUnisonの機能

非規範的な調査記録。環境: UCM `release/2.0.2`(2026-11-22 build)、`@unison/base` 8.2.1、macOS arm64。実機で動かして確かめた項目と、存在だけ確認した項目、未確認の項目を区別する。

## 結論

build tool、broker、workerをUnisonで実装する方針は、**成立する見込み**がある。必要な機能は、おおむね揃っている。ただし、次の欠落があり、設計で補う必要がある。

- child processに、環境変数とcwdを直接指定できない。
- symlink、hardlink、file copy、chmod(mode)、file lockの操作がない。
- UCMでの`BUILD.u`の評価に、1回あたり約1秒かかる(processを使い回すと約0.6秒。内訳は[UCMでの評価の時間](#ucmでの評価の時間))。

## 確認した項目

| 項目 | 結果 | 内容 |
| --- | --- | --- |
| process起動 | 動作 | `IO.Process.start : Text -> [Text] ->{IO} (Handle, Handle, Handle, Process)`。`wait`、`exitCode`、`kill`がある。stdout、stderr、exit codeを取得できた。 |
| 環境変数とcwd | 回避が必要 | `start`に、環境変数とcwdの引数がない。`/usr/bin/env -i A=1 ...`と`sh -c 'cd dir && ...'`で指定できた。 |
| stdoutとstderrの並行読み出し | 動作 | `IO.concurrent.fork`と`Promise`で、stdoutとstderrを並行に読んだ。1MBずつ出力するprocessで、deadlockしなかった。 |
| fileの入出力 | 動作 | `readFile`、`writeFile`、`appendFile`、`open`(Handle、stream)、`exists`、`isDirectory`、`getSize`、`getTimestamp`。 |
| directory | 動作 | `createDirectory`、`directoryContents`、`removeDirectory`、`renameDirectory`、`createTempDirectory`。 |
| file属性 | 部分的 | `getPermissions` / `setPermissions`は、`Permissions`(Booleanの組)。modeの細かい指定はできない。 |
| SHA-256 | 動作 | `crypto.hashBytes HashAlgorithm.Sha2_256`。200MBのfileの読み込みとhashで、起動を除き約0.5秒。`shasum -a 256`と一致した。 |
| 値の直列化 | 動作 | `Value.value`、`reflection.Value.serialize_v4`、`Value.deserialize`、`Value.load`。 |
| 型定義なしでのdecode | 動作 | `structural type`のdataを直列化し、型の定義を持たない別のcodebaseで、同じ宣言を書いてdecodeできた。型定義の転送は不要だった。 |
| compile | 動作 | `compile`で`.uc`を作り、`ucm run.compiled`で実行できた。起動は40〜60ms。 |
| bundle | 動作 | `ucm bundle`で、自己完結の実行形式(約24MB)を作れた。起動は約20ms。 |
| UCMの子processとしての起動 | 動作 | UCMで動くUnisonのprogramが、`ucm run.file`と`ucm run.compiled`を子processとして起動し、stdoutを読めた。 |
| UCMでのfileの評価 | 動作 | `ucm -C <codebase> run.file <file> <symbol>`。baseのみのcodebaseで、1回約1秒。 |
| Shareからの取得 | 動作 | `lib.install @unison/base`、`@unison/json`、`@unison/http`、`@unison/routes`が成功した。http、json、routesのinstallには、数分かかった(原因は未確認)。 |

## UCMでの評価の時間

baseを入れたcodebaseでの測定(macOS arm64、数回の測定で、おおよその値)。

| 測定 | 時間 |
| --- | --- |
| codebaseを開いて終了(`ucm -C <codebase> --exit`) | 約0.17秒 |
| `run.file`で、何もしないfileを評価(baseを使わない) | 約0.45秒 |
| `run.file`で、baseを使う小さなfileを評価 | 約0.97秒 |
| `ucm mcp`のprocessを使い回して、同じfileを評価(2回目以降) | 約0.57秒 |

- 起動のcostだけではない。processを使い回すと、約0.4秒短くなるが、約0.6秒は残る。残りは、fileのtypecheckと実行の時間と思われる(内訳は未測定)。
- fileの大きさや、依存するlibraryの量で、時間は変わる。実際の`BUILD.u`での測定は未実施。
- `ucm version`が約1.8秒かかる測定があった。原因は不明(初回の影響の可能性がある)。

## 存在だけ確認した項目(実行は未確認)

- `@unison/json`(`Decoder`)、`@unison/http`(client、server、websocket)。
- `TcpConnect` ability(TLS client)。
- `ucm mcp`(stdin / stdoutのMCP server。`transcript-io`など、codeを実行できるtoolがある)。

## 欠落している機能

次は、`@unison/base`と`find.all`で、見つからなかった。

- symlinkの作成、読み取り。hardlink。file copy。`chmod`(mode指定)。file lock。
- processへの環境変数、cwd、resource制限の指定。

回避は、外部の命令(`cp`、`ln`、`chmod`、`tar`、`env`、`sh`)をprocessとして起動することになる。入力の配置(materialize)で、小さなfileを大量に扱う場合は、processの起動回数が性能に効く。`cp -R`や`tar`で、まとめて扱う必要がある。

## 設計への示唆

- **Action objectは、`structural type`のdataにする**。型の定義を、workerへ転送しなくても、decodeできる。型の構造を変えると、hashが変わるため、Action protocol versionで管理する。`unique type`は、宣言ごとにhashが異なるため、protocolの型には向かない。
- **sandboxの実行は、外部の命令で構成する**。macOSの`sandbox-exec`、Linuxのcontainerなどを、`IO.Process.start`で起動する。環境変数とcwdも、wrapperで指定する。
- **`BUILD.u`の評価の約1秒**は、processを使い回しても、約0.6秒は残る。評価の結果を、読み取り集合と定義のhashでcacheすること([instantiation cache](../../spec/caching/instantiation-cache.md))と、複数のtargetの評価をまとめることが、重要になる。query単位でprocessを起動する方式は、遅い。
- **bundle**は、workerの配布形式として、有望である(起動が速く、UCMが不要)。

## 未確認の項目

- HTTPのserverとclientの実動。JSONのencodeとdecodeの使い勝手。
- 大きなfileの、増分のhash(chunkごと)と、メモリの使用量。
- 起動した多数のprocessの同時実行。timeoutとsleep。
- `Value.load`が、足りない`term`(関数)に対して`Left`を返すこと(data以外のcode)。
- 実際の`BUILD.u`の大きさでの、評価の時間とtypecheckの内訳。
- Linux x86_64での動作(今回はmacOS arm64のみ)。
- 長時間動くprogramの、メモリとGCの挙動。

## 再現の手がかり

- `ucm -C <codebase> transcript.in-place <file>.md`で、codebaseを変更しながら実行できる。transcriptは、最初に失敗したstanzaで止まる。
- `find`は`lib`を検索しない。`find.all`を使う。
- `run.file`には`-p`(project指定)を付けられない。
