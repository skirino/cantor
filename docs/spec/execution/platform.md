# 対応platform

## 目的とscope

build tool、execution worker、Actionの実行が対象とするplatformと、platformごとの制約を定義する。

## 初期のtarget

初期に動作をtargetとするplatformは次の三つである。

- macOS arm64
- Linux arm64
- Linux x86_64

macOS arm64上のcontainerやVMで動くworkerは、nativeに動くLinux arm64のplatformで参加する。Linux x86_64は、x86_64のhost(またはVM)で動くworkerのplatformであり、macOS arm64上のemulationで動くworkerを、Linux x86_64として扱わない(下の「workerの実行形態」)。

対応platformは広いほうが望ましいが、上記以外は初期の要件にしない。

## 要件・制約

- build toolとexecution workerは、それぞれ上記のplatformで動作できなければならない。
- build toolのplatformと、Actionを実行するworkerのplatformは異なってよい(例: macOS arm64のbuild toolからLinux x86_64のworkerへ依頼する)。

## configurationとplatform

configurationは、**どのplatform向けのbuildか**を含む。初期はクロスコンパイルを扱わないため、configurationの対象platformと、そのbuildのActionを実行するworkerのplatformは一致していなければならない。Actionの`platform / worker requirements`は、configurationから決まる。

- 対象platformのbuildを実行できないworkerに、そのplatformのActionを割り当ててはならない(例: Linux向けのbuildができないmacOSのworkerに、Linux向けActionを渡さない)。
- brokerは、Actionの`platform / worker requirements`と、workerが申告するplatform等の能力を照合し、適合するworkerにだけdispatchする。この照合には、言語ruleやProviderの解釈を必要としない。
- 一つのbrokerは、configurationの異なる複数のclient(build tool)とworkerからの接続を同時に受け付ける。各clientのActionは、そのconfigurationに適合するworkerだけに割り当てられる。
- 一つのbuildが対象とするconfigurationは、初期は一つに限る。クロスコンパイルや、一つのbuild内での複数configurationは初期の要件にしない([query解決](../planning/query-resolution.md)の未決事項)。

## 基盤の環境

Actionのsandboxには、宣言した入力のほかに、workerが提供する**基盤の環境**が暗黙に含まれる。基盤の環境は最小限とし、OSが提供するもの(libc、動的loader、OSのsystem library)を中心とする。それ以外のtool(compiler、interpreter、build tool、展開toolなど)は、基盤に含めず、[toolchain](../hermeticity/network-fetch.md#toolchainの入手)として宣言した入力で渡す。

- 基盤の環境には識別子を持たせる。識別子は、platformの一部として扱い、[Action key](../caching/action-cache-identity.md)に入る。基盤の違いは結果を変えうるためである。
  - Linux: containerのimageをdigestで固定して識別する。
  - macOS: OSの版を識別子の一部とする。macOS上で、どの隔離の手段を使うかは未決事項に従う。
- 同じplatformで動く複数のworkerは、同じ基盤の環境の識別子を持たなければならない。brokerは、識別子が一致するworkerにだけdispatchする。
- 基盤の環境を更新すると識別子が変わり、cacheは共有されなくなる。基盤の環境の更新は、意図して行う操作とする。

## configurationの構成

configurationは、次で構成する。

- 対象platform(必須)
- 利用者が渡す設定値(Actionへ渡す環境変数の明示的な指定など)。[設定file](../build-sources/settings.md)と、実行ごとの指定から決まる

ruleは、configurationを読んで、Actionの内容(command、環境)を変えられる。変わった内容は、通常の規則で[Action key](../caching/action-cache-identity.md)に反映される。configurationそのものは、Action keyに直接は入らない。

- 環境変数は、configurationの設定値として明示的に指定されたものだけを、Actionへ渡す。host / brokerの環境変数をそのまま渡さない([入力隔離](../hermeticity/input-isolation.md))。
- buildの種類(debug / release、最適化)や、target固有のオプション(Bazelの`--define`相当)は、初期は必須としない。必要になった時点で、configurationの設定値として加える。
- testの引数やフィルタ(特定のtestだけを実行する、など)は、configurationではなく、testのActionを作るときの**実行時の指定**とする。指定された引数は、そのtestのActionの内容(command、環境)に反映され、Action keyに入る。

## configurationの選択

- 利用者は、`build` / `test`の指定で、対象platformを明示してconfigurationを選べる。たとえばmacOS arm64のbuild toolから、Linux x86_64向けにbuildできる。
- 指定がなければ、build tool自身のplatformを対象とするconfigurationを既定とする。したがって、一つのbuildのconfigurationは、指定の有無によらず、暗黙ではなく一つに定まる。
- 指定されたplatformが対応platformでない場合や、そのplatformのActionを実行できるworkerが無い場合は、errorとする。
- 初期は、platformごとにtargetの定義を変える仕組み(`select`など)を設けない。同じtargetの定義が、どのconfigurationでも使われる。ruleが、configurationの対象platformに応じて、Actionの内容を変えることはできる。
- 指定の具体的な綴りは[design](../../design/README.md)で決める。

## platformごとの隔離の制限

- macOS arm64では、Actionごとにnetwork空間を隔離できない。loopbackのportが、同時に動くActionの間で共有され、衝突しうる。この制限は[network取得](../hermeticity/network-fetch.md)の規則(loopbackは使える)の下で受け入れる。Linuxでは、Actionごとに隔離する。

## workerの実行形態

workerが同じplatformの要件を満たすなら、実行形態(物理host、container、VM)は問わない。たとえばmacOS上のcontainerやVMでLinuxのworkerを動かし、worker fleetに参加させてよい。余剰のCPU時間を活用する用途を想定する。

- workerが名乗るplatformは、そのworkerが**nativeに**動くplatformに限る。emulation(たとえばApple siliconの上で、x86_64のcontainerをQEMUで動かす)で動くworkerを、nativeなplatform(Linux x86_64)として登録してはならない。emulationは、性能、命令や、時刻・並行性の挙動、Hermitの可否が、nativeと違い、結果の同一視の前提(同じplatformは同じ結果)を弱めるためである。
- そのため、Apple siliconのmacOSでは、Linux向けのActionは、Linux arm64として実行する。Linux x86_64向けのActionは、x86_64のhostのworkerが必要である。
- platformはAction keyに反映する。異なるplatformの出力を同一視しない。
- [Hermitによるdeterministic / chaos実行](../determinism/hermit.md)は、Hermitの制約によりLinux x86_64のworkerでのみ使える。macOS arm64では`Normal`のみとする。ActionのplatformがLinux x86_64以外であるのに`Deterministic` / `Chaos`が指定された場合は、errorとする([ExecutionPolicyとplatform](../determinism/execution-policy.md#executionpolicyとplatform))。

## 未決事項

- Unison runtime(`unisonrt`、bundle)が上記platformで利用できる範囲の確認。
- [入力隔離](../hermeticity/input-isolation.md)の手段(container、OS sandbox)のplatformごとの違い。特にmacOS arm64上のworkerで、どの手段で隔離するか。求める水準は[脅威モデル](../hermeticity/spec.md)に示す、意図しない副作用の防止である。
- local executionをmacOS arm64で行う場合の、Linux向けcontainer image(digest固定)の扱い。
