# cacheの使い方

## 目的とscope

buildの実行ごとに、cacheをどう使うかを切り替える方法を定義する。Actionごとのcache policyではなく、build全体の指定である。Action keyの意味([Action Cache identity](action-cache-identity.md))は変えない。

## 使い方の選択肢

実行ごとの指定、または[設定file](../build-sources/settings.md)で、次の三つから選べる。

- **読み書き(既定)**: cacheを読み、結果を書く。
- **読み取り専用**: cacheを読むが、書かない。たとえば、開発者のmachineは読むだけにして、CIだけが書く運用に使う。隔離が弱いplatform(macOS)で、未宣言のhost状態に依存した結果が、共有のcacheに書かれることを避けられる。
- **使わない**: cacheを**読まず、書かない**。すべてのActionを再実行し、既存のcacheを変えない。再現性の確認や、cacheの汚染が疑われる場合に使う。

localのcacheとremoteのcacheは、それぞれ別に選べる。たとえば、localだけを使い、remoteを使わない、という指定ができる。

## 対象

この選択の対象は、**Action Cache**と、それが指すCASの出力である。discovery cache、instantiation cache、compile cacheは、plan側のcacheであり、再利用の正しさが読み取り集合やhashで保たれるため、この選択の対象にしない。plan側のcacheも無効にしたい場合は、別の指定として、必要になった時点で加える。

## 要件

- この選択は、Action keyに影響しない。同じActionは、選択によらず同じkeyを持つ。
- 「読み書き」で書く場合は、[先勝ち](action-cache-identity.md#entryの意味)の規則に従う。
- 具体的な名前と形は[design](../../design/README.md)で決める。
