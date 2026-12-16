# 設定fileの実現方式

対応するspec: [設定file](../../spec/build-sources/settings.md)。

## repo設定

repo設定のfileの名前は`cantor.toml`とする(決定)。形式はTOMLである。repositoryのrootに置き、commitする。このfileがあるdirectoryが、repositoryのrootである([repositoryのrootとlabel](../../spec/planning/query-resolution.md#repositoryのrootとlabel))。

## 利用者・machine設定(未決)

利用者・machine設定のfileの名前と置き場所は未決である。Bazelの利用者用のrcfile(存在すれば読む)のような形を参考にする。commitされないように、repositoryの外か、無視される位置に置く。
