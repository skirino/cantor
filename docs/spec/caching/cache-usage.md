# cacheの使い方

## 目的とscope

buildの実行ごとに、cacheをどう使うかを切り替える方法を定義する。Actionごとのcache policyではなく、build全体の指定である。Action keyの意味([Action Cache identity](action-cache-identity.md))は変えない。

## 使い方の選択肢

実行ごとの指定、または[設定file](../build-sources/settings.md)で、次の三つから選べる。

- **読み書き(既定)**: cacheを読み、結果を書く。
- **読み取り専用**: cacheを読むが、結果を書かない。たとえば、開発者のmachineは読むだけにして、CIだけが書く運用に使う。隔離が弱いplatform(macOS)で、未宣言のhost状態に依存した結果が、共有のcacheに書かれることを避けられる。
- **使わない**: cacheを読まず、すべてのActionを再実行する。再現性の確認や、cacheの汚染が疑われる場合に使う。

localのcacheとremoteのcacheは、それぞれ別に選べる。たとえば、localだけを使い、remoteを使わない、という指定ができる。

## 要件

- この選択は、Action keyに影響しない。同じActionは、選択によらず同じkeyを持つ。
- 「使わない」場合も、実行した結果は、[先勝ち](action-cache-identity.md#entryの意味)の規則に従う。cacheを書かない指定であれば、書かない。
- 具体的な名前と形は[design](../../design/README.md)で決める。
