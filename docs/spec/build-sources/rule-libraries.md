# rule libraryの入手

## 目的とscope

BUILD.uが依存するUnison製のrule libraryを、どこから、どのように入手して固定するかを定義する。Actionが使うtoolchainや外部依存の入手は、[network取得とtoolchainの入手](../hermeticity/network-fetch.md)に従う。

## 方針

rule libraryは、**Unison Share**から入手することを標準とする。取得、版の固定、依存の解決は、Unison(UCM)の仕組みに任せる。cantor-build独自のpackage managerや、`rules_*`のような別のversion管理の仕組みを持たない。

- Unisonのcodeは内容のhashで同一性が決まる。そのため、libraryの版の違いを、名前やversion番号の解決ではなく、definitionのhashで扱える。
- 使うlibraryの版は、**repositoryの中に記録する**。UCMのcodebaseは、repositoryの外にある派生物であり、記録から作り直せる。buildは、記録された版のlibraryだけを使う。
- 記録は、libraryの版(Shareのrelease)と、その内容から決まるhashを含み、build toolは、codebaseのlibraryがhashと一致することを確認してから使う。UCMは、この不一致を検出しないため、build toolが検査する。一致しなければ、buildを始めずに、errorとする。
- 利用者がrule libraryを入手・更新する操作は、UCMの仕組みを通じて行う。[UCM](ucm.md)と同様に、利用者がUCMの存在を意識しなくて済むことが望ましいが、UCMを直接使うことは妨げない。

## 取得の位置付け

rule libraryの取得は、plan側の処理であり、Actionではない。取得したlibraryは、固定された版のhashで検証できなければならない。固定された版と異なる内容は使わない。取得済みのlibraryがlocalにあれば、取得元が失われていてもbuildできる([network取得](../hermeticity/network-fetch.md)の方針と同じ)。

## 未決事項

- Unison Share以外の置き場(社内のregistry、他のrepository)を使う場合の扱い。必要になるまで後回しとする。
- plan側のnetwork accessの方針と、認証が必要なlibraryの扱い。
