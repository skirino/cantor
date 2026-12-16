# Spike: UCM frontendの統合の方式

非規範的な調査記録。環境は[Unisonの機能の調査](unison-capabilities.md)と同じ(UCM `release/2.0.2`、macOS arm64)。Unisonのprogram(build tool)が、`BUILD.u`などのUnisonのsourceを評価する方法を比較する。

## 結論

- Unisonのprogramが、実行時に、自分のcodebaseを操作する(sourceのparse、typecheck、codebaseの編集)APIは、**ない**。`@unison/base`に、parse、typecheck、codebaseを扱うAPIは見つからなかった。source frontendは、UCMだけにある。
- 実行時に使えるreflectionのAPIは、**コンパイル済みのcode**を扱う(`Code.lookup`、`Code.cache_`、`Code.serialize`、`Value.dependencies`、`Value.load`など)。
- したがって、UCMを使う形になる。方式は、次の表のとおり。**UCMをコンパイラとして使い、コンパイル済みの`.uc`をcacheして、評価ごとに起動する方式(C)**が、最も現実的である。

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

## 推奨する構成(方式C)

```text
source(BUILD.u、rule library)
  ↓ UCMでcompile(sourceのhashとUCMの版でcache)
コンパイル済みの.uc
  ↓ 評価ごとにunisonrtで起動(target名、configuration、読むfileの内容を渡す)
TargetSpec / Providerなど(JSONなど)と、読み取り集合
```

- UCMは、sourceが変わったときのcompileだけに使う。評価の時間は、約0.07秒になる。
- `Build` abilityのhandlerは、compileされたprogramの中に持つ。handlerの内部では`IO`を使い、利用者のcodeは、型により`Build`の操作に限られる。handlerが、読んだfileと列挙したdirectoryを、読み取り集合として出力する。
- 動的拡張も、拡張の入力のJSONを渡して、同じ`.uc`を起動する形で実現できる。
- spec([UCM](../../spec/build-sources/ucm.md))の「UCMが必須」は、「sourceのcompileに必要。cache済みの`.uc`の評価には、`unisonrt`だけで足りる」と言い直せる可能性がある(spec側の変更は未実施)。

## 未確認の項目と懸念

- **compileの単位と時間**: `.uc`はprogram全体である。package(`BUILD.u`)ごとにcompileすると、rule libraryのcodeを、packageごとに重複してcompileする。rule libraryが大きい場合(例: `@unison/json`、`@unison/http`に依存)の、compile時間と`.uc`の大きさは、未測定。
- **codebaseの管理**: compileには、rule libraryを入れたcodebase(project)が要る。このcodebaseの置き場所と、版の固定(Unison Shareとの関係)は、[rule libraryの入手](../../spec/build-sources/rule-libraries.md)の未決に関わる。
- **評価の入力の渡し方**: target名、configuration、読む対象のfileの内容を、引数、stdin、fileのどれで渡すか。
- **方式Dの検証の範囲**: `Code.serialize 4`で、上の例が動いた。ただし、実際のrule libraryの規模、`Code.cache_`の時間とメモリ、`Value.load`の型の検査(読み込む型は、呼び出し側が宣言する。実行時には検査されない)、直列化の版の互換性(UCMの版を上げたとき)は、未確認。
- **方式Eと、`ucm mcp`の評価の詳細**: 未測定。
