# 設定fileの実現方式

対応するspec: [設定file](../../spec/build-sources/settings.md)。

## repo設定

repo設定のfileの名前は`cantor.toml`とする(決定)。形式はTOMLである。repositoryのrootに置き、commitする。このfileがあるdirectoryが、repositoryのrootである([repositoryのrootとlabel](../../spec/planning/query-resolution.md#repositoryのrootとlabel))。

## 利用者・machine設定(未決)

利用者・machine設定のfileの名前と置き場所は未決である。Bazelの利用者用のrcfile(存在すれば読む)のような形を参考にする。commitされないように、repositoryの外か、無視される位置に置く。

## cantor-buildの版の固定と起動(未決)

[cantor-buildの版の固定](../../spec/build-sources/settings.md#cantor-buildの版の固定)の実現方式は未決である。`cantor.toml`に版を書く形と、版が違うときに正しい版を自動で入手して実行する起動の仕組み(Bazelのbazelisk相当)を検討する。UCMの版をcantor-buildの版に紐づけて配布する方法も、ここで決める。
