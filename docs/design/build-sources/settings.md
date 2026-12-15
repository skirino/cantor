# 設定fileの実現方式(未決)

対応するspec: [設定file](../../spec/build-sources/settings.md)。

repo設定と、利用者・machine設定のfileの名前、形式、置き場所は未決である。Bazelの`.bazelrc`(repoの設定)と、利用者用のrcfile(存在すれば読む)のような形を参考にする。利用者用のfileは、commitされないように、repositoryの外か、無視される位置に置く。
