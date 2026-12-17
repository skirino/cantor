# build / test の成果物と結果の報告

## 目的とscope

利用者が`build` / `test`を実行したときに、何が成果物になり、結果が利用者へどう返るかを定義する。基本はBazelと同じ振る舞いとする。cache hit / missやlocal / remoteの区別は、ここで定める結果の意味を変えない。

コマンドの綴りやoptionの名前、出力先のdirectory構成などの具体形は[design](../../design/README.md)で決める。

## 既定の出力

targetは、利用者が`build`で要求したときに得たい**既定の出力**(Artifact / ArtifactTree)を宣言できる。

- 既定の出力は、engine coreが解釈する[標準の公開情報](../model/target.md#標準の公開情報)の一つである。何を既定にするかはrule / adapterが決める。
- `build <target>`は、そのtargetの既定の出力を作る。target配下のすべての出力やtransitiveな依存の出力を、利用者へ返す対象にはしない。
- 既定の出力以外の出力を選んで要求する仕組み(Bazelのoutput group相当)は、必要になった時点で追加する。現時点では既定の出力のみを扱う。

## 出力の取り出し(materialize)

remote実行では、出力はCASにある。

- 要求されたtargetの既定の出力は、利用者がlocalで使えるよう、build toolがCASからlocalへ取り出す。これを既定とする。
- 要求されたtargetの依存先の出力(中間成果物)は、取り出さない。必要な場合はActionの入力として、実行するworkerがCASから取得する。
- 取り出しを省略し、digestだけを報告するモードを持てる。その場合、結果にはlocalに無いことと、各出力のdigestを示す。
- 取り出した出力の配置先と、その内容がbuild間で変わらないことの扱いは設計で決める。
- local実行でも、既定の出力が利用者から見える状態になるという結果は同じである。

## buildの結果

- 要求した全targetの既定の出力が揃った場合、成功とする。
- いずれかのActionが失敗した場合、失敗とする。失敗したActionの、target / Action、exit status、stdout / stderrを報告する。
- 既定では、失敗を検出した時点で新しいActionの開始を止める。実行中のActionの扱い(完了を待つか、取り消すか)は[scheduling](scheduling.md)の異常系の課題とする。
- 依存関係のない部分をできるだけ続行し、失敗をすべて集める**keep-going**モードを持てる。keep-goingでは、失敗したActionに依存するtargetは作れず、その旨を報告する。

## plan構築中のエラー

Actionの前に起きるエラー(`BUILD.u`のtypecheck、target instantiation、graphの検証、discoveryや動的拡張が返した不正な結果)も、Actionの失敗と同じ規則で扱う。

- エラーが出たtargetは、buildできない。それに依存するtargetも、buildできない。
- 既定では、エラーを検出した時点で、新しいActionの開始を止める。keep-goingでは、エラーのない独立した部分を続行する。
- 報告には、該当のtargetと、可能なら生成元(package、定義、discoveryのrecipe)を含める([Graph検証](../planning/graph-validation.md)の規則)。
- 終了状態は、build失敗に含める。

## stdout / stderr

Actionのstdout / stderrは、ActionResultが参照として保持する。

- 失敗したActionのstdout / stderrは、常に報告する。
- 成功したActionのstdout / stderrは、既定では表示しない。保存された内容は、logへの参照として、利用者が参照できる。
- cache hitの場合も、保存された内容を同じように参照できる。実行したときと、cacheから得たときで、報告の形は変わらない。
- stdout / stderrは、[Action key](../caching/action-cache-identity.md)にも、出力のdigestにも入らない。内容が実行ごとに変わっても(時刻の表示など)、cacheの再利用を妨げない。
- 成功したActionのstdout / stderr(compilerの警告など)を表示するかは、利用者が指定できる。具体的な指定は[design](../../design/README.md)で決める。

## testの宣言

`test <target>`は、testを表すtargetの出力を作った上で、そのtestを実行する。

targetがtestであることは、[標準の公開情報](../model/target.md#標準の公開情報)の一つである**test情報**を持つことで宣言する。Bazelの`test = True`のruleに相当する。engine coreは言語固有のruleの種類を解釈せず、test情報の有無だけでtestを判断する。

- test情報は、最低限、次の情報を持つ。
  - testとして実行するcommandと引数
  - 実行に必要な入力(data、実行時の依存)。通常のActionと同じくArtifactの参照で表す。
  - 環境変数
  - timeout
- `test <target>`は、test情報を持つtargetを選び、その情報からtestのActionを作る。Actionは通常のActionと同じ規則(入力隔離、Action key、cache)に従う。
- `test //...`のようにtargetの集合を指定した場合は、その範囲でtest情報を持つtargetだけをtestとして実行する。それ以外のtargetは、buildだけを行う。
- test情報を持たないtargetを`test`で明示的に指定した場合は、errorとする。
- 標準の公開情報の有無は静的に決まるため、どのtargetがtestかは、[動的拡張](../planning/dynamic-graph.md)の評価前でも判断できる。動的拡張で追加されたtargetのtest情報は、拡張の後で確定する。

test情報の型の形、環境変数の名前、結果fileの扱いは[design](../../design/model/provider-and-action.md)で決める。

## testの実行と結果

- testの成否はBazelと同じく、exit statusが0なら成功、0以外なら失敗とする。
- testの実行はActionであり、cacheの対象とする。その結果は、実行したときと、cacheから得たときで同じ形で報告する。cache hitだったことは結果に示す。
- testごとに、成功 / 失敗 / 実行できなかった(buildの失敗)などの状態と、log(stdout / stderr)への参照を報告する。
- 要求された範囲のtestがすべて成功した場合だけ、全体を成功とする。
- 失敗したtestのlogは利用者が参照できる状態にする。どこに取り出すかは設計で決める。
- 失敗したAction / testの結果はcacheされず、次のbuildで再実行される([cacheする結果](../caching/action-cache-identity.md))。

## 利用者による中断

利用者が`build` / `test`を中断した場合(Ctrl-Cなど)の振る舞いは、次のとおりとする。

- 新しいActionの開始を止め、実行中のActionの取り消しを試みる。取り消しに失敗しても、待たずに終了してよい。
- 取り消されたActionの結果は、[cacheされない](../caching/action-cache-identity.md)。すでに完了してcacheされた結果は、そのまま残る。
- 終了状態は、「中断」とし、build失敗やtestの失敗と区別する。
- 取り消しの手順(実行中のcommandを止める、結果を捨てる)は、[scheduling](scheduling.md#異常系)に従う。

## 終了状態

コマンドの終了状態は、少なくとも次を区別する。

- 成功
- build失敗(Actionの失敗、graphの検証失敗など)
- testの失敗(buildは成功し、testが失敗した)
- 要求したtargetが無い、引数が不正など、利用者の指定の誤り
- 利用者による中断

具体的な値は設計で決める。

## 未決

- output groupなど、既定以外の出力を選ぶ仕組み。
- 取り出しの省略(digestのみ)の既定にするかどうか。
- 「cacheしない」「常に再実行」のpolicy、flaky testの検出・再試行(現時点では持たない)。
