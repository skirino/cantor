# Spike: UCM frontendの統合の方式

非規範的な調査記録。環境は[Unisonの機能の調査](unison-capabilities.md)と同じ(UCM `release/2.0.2`、macOS arm64)。Unisonのprogram(build tool)が、`BUILD.u`などのUnisonのsourceを評価する方法を比較する。

## 結論

- Unisonのprogramが、実行時に、自分のcodebaseを操作する(sourceのparse、typecheck、codebaseの編集)APIは、**ない**。`@unison/base`に、parse、typecheck、codebaseを扱うAPIは見つからなかった。source frontendは、UCMだけにある。
- 実行時に使えるreflectionのAPIは、**コンパイル済みのcode**を扱う(`Code.lookup`、`Code.cache_`、`Code.serialize`、`Value.dependencies`、`Value.load`など)。
- したがって、UCMを使う形になる。方式は、次の表のとおり。UCMは、sourceをcodeにするコンパイラとして使う。実規模の測定(下記)では、**codeをbuild toolのprocessへ読み込む方式(D)**が、評価の時間と、Providerの値の受け渡しの点で有利だった。

## 方式の比較

| 方式 | 内容 | 評価1回あたりの時間 | 評価 |
| --- | --- | --- | --- |
| A. 評価ごとにUCMを起動 | `ucm run.file <file> <symbol>`を、子processで起動する。 | 約1秒 | 単純だが遅い。 |
| B. UCMを使い回す | `ucm mcp`(stdin / stdoutのJSON-RPC)を、常駐させ、`transcript-io`で評価する。 | 約0.6秒 | 使い回しの効果は限定的。結果はtranscript(markdown)から取り出す必要がある。 |
| C. UCMをコンパイラとして使う | `ucm compile`で`.uc`を作り、cacheする。評価ごとに`unisonrt`(`ucm run.compiled`)で起動する。 | compileは約0.5秒(source変更時のみ)。評価は約0.07秒 | **推奨**。任意のbuiltinを使える。 |
| D. codeを直接loadする | UCMが作った`Code`を`Code.serialize 4`で直列化し、build toolのprocessが、`Code.cache_`で読み込んで、process内で実行する。 | processの内で実行(測定は未実施) | 動作を確認した。UCMは、codeを作るときだけ必要。 |
| E. codebase serverとLSP | `ucm headless`のHTTP APIや、LSPを使う。 | 未測定 | 定義の参照と、typecheckの診断が中心。評価は未確認。 |

## 確認したこと

- **D: codeの運搬は動く**。UCMで動くprogramが、関数の値(`Text -> Spec3`)と、依存するcode(3個の定義)を直列化した。別のcodebase(その関数の定義を持たない)で、`Value.load`は、最初は足りない定義を1つ返し、`Code.cache_`でcodeを読み込んだ後は、その関数を実行できた。コンパイル済みの`.uc`として実行しても同じで、UCMのcodebaseは不要だった(約0.05秒)。
- **D: 直列化の版に注意**。`Code.serialize_v3`は、依存するcodeに一部のbuiltin(foreign operation。確認した例は`Char_Class_not`(`Text.split`)、`Text_toUtf8`、`Bytes_toBase16`)が含まれると、`could not serialize foreign operation`で失敗する。**`Code.serialize 4`(版を指定する形)では成功する**。`Text.split`、`toUtf8`、`toBase16`、hash、`Map`を使う、83個の定義(約36KB)を直列化し、定義を持たない別のcodebaseで、読み込んで実行できた(結果のSHA-256は`shasum`と一致)。`.uc`にcompileした消費側も、UCMなしで動いた(約0.07秒)。
- **C: compileは任意のbuiltinを扱える**。上と同じ`Text.split`、`toUtf8`、`toBase16`、hash、`Map`を使ったprogramを、`compile`でき、`.uc`(約133KB)を約0.07秒で実行できた。compile自体は約0.5秒。
- **UCMのprocessの起動**: Unisonのprogramが、UCMを子processとして起動し、stdoutを読むことは、動作を確認した。

## DとCの比較(実規模の測定)

評価する関数は、`@unison/json`(parseと`Decoder`)と`@unison/http`(`HttpRequest`と`Headers`)を使う。依存するcodeは289個の定義である。macOS arm64、UCM `release/2.0.2`。

| 項目 | D(codeを読み込む) | C(`.uc`をcompile) |
| --- | --- | --- |
| UCMでの準備(typecheckとcodeの作成) | 約3.0秒(closureの収集と直列化を含む) | compileで約1.6秒 |
| 成果物の大きさ | bundle 約140KB(消費側のprogramは約44KB) | `.uc` 約660KB |
| 評価の起動 | 0.11秒(bundleの読み込みと1回の評価。processの起動を含む) | 0.13秒(1回の評価。processごと) |
| 評価を1000回 | 0.15秒(1回あたり約40μs。同じprocess内) | 0.16秒(同じprocess内。processを分けると、0.13秒×1000) |
| 型の検査 | 読み込む型は、呼び出し側が宣言し、実行時に検査されない(下記) | programの全体をtypecheckする |
| UCMの版をまたぐ | 2.0.2が作ったbundleを、2.0.1が読み込み、実行できた | 2.0.2の`.uc`は、2.0.1では実行できない(版が違うと拒否される) |

- 定義の数が増えると、bundleは、ほぼ線形に大きくなる(83個で約36KB、289個で約140KB。1定義あたり約0.5KB)。数千個の定義での時間は、測定していない。
- Cでは、processごとの起動(約0.13秒)が、targetの数だけかかる。1つのprocessで、複数のtargetをまとめて評価する(batch)必要がある。Dでは、読み込みが1回で、評価ごとの費用は小さい。
- **Dの型の安全性**: 読み込む型を、実際と異なる型で宣言しても、`Value.load`は成功し、誤った値を返した(`Nat`と宣言して、`TSpec`を読み、`18446744073709551615`が返った)。型の取り違えは、実行時に検出されない。対策として、bundleに、期待する型のhashや版の印を含め、読み込む前に照合する必要がある。
- **Cの版の固定**: `.uc`は、compileしたUCMの版でしか実行できない。UCMの版を固定する方針([cantor-buildの版の固定](../../spec/build-sources/settings.md#cantor-buildの版の固定))と合う。
- **Dの版の互換**: 2.0.1と2.0.2の間では、直列化(`Code.serialize 4`)が互換だった。主版をまたぐ互換は、未確認である。

## 推奨する構成

**方式D(codeを読み込む)を主とし、UCMはcodeを作るコンパイラとして使う**。方式Cは、Dに問題が見つかった場合の代替にする。

```text
source(BUILD.u、rule library)
  ↓ UCMでtypecheckし、定義のclosureのcodeを直列化(定義のhashとUCMの版でcache)
code bundle(Code.serialize 4)
  ↓ build toolのprocessが、Code.cache_で読み込む(UCMなし)
process内で評価(Providerの値は、型付きのまま、targetの間で受け渡す)
```

- 評価は、build toolのprocessの中で行う。別のprocessに分けない。そのため、spec([`Build` ability](../../spec/language-rules/typed-unison-rules.md))の暗黙の前提(plan構築は、build toolの中)と合う。
- UCMは、sourceが変わったときの、bundleの作成にだけ使う(約3秒、cache可能)。評価のたびには、使わない。
- bundleは、定義のhashで作るため、cacheのkeyを、「そのtargetの定義のclosureのhash」にできる。無関係な定義の変更で、cacheが無効にならない。
- `Build` abilityのhandlerは、build toolの側に持つ。読み取り集合の記録は、handlerが行う。
- 動的拡張は、拡張の関数をbundleにして、同じように読み込む。
- 型の取り違えを避けるため、bundleに、期待する型の印を含め、読み込む前に照合する。

## 未確認の項目と懸念

- **Dの規模**: 数千個の定義での、bundleの大きさと、`Code.cache_`の時間とメモリは、未測定(289個で約0.05秒)。
- **Dの型の印**: bundleに期待する型の印を含め、読み込む前に照合する方法は、未実装(型の取り違えの実証のみ)。
- **Dの版の互換**: 主版をまたぐ直列化の互換は、未確認(2.0.1と2.0.2は互換)。
- **Cを代替にする場合の単位**: `.uc`はprogram全体である。packageごとにcompileすると、rule libraryのcodeが重複する。
- **codebaseの管理**: bundleの作成には、rule libraryを入れたcodebase(project)が要る。置き場所と、版の固定(Unison Shareとの関係)は、[rule libraryの入手](../../spec/build-sources/rule-libraries.md)の未決に関わる。
- **評価の入力の渡し方**: target名、configuration、読む対象のfileの内容の渡し方。Dでは、関数の引数として渡せる。
- **bundleの作成の入力**: UCMが、`BUILD.u`のsourceから、どの定義を、bundleの起点にするか(targetごとか、packageごとか)。
- **方式Eと、`ucm mcp`の評価の詳細**: 未測定。
