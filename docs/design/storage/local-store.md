# local disk storeの実装形(最初の縦の一本)

対応するspec: [CAS](../../spec/storage/cas.md)、[Action Cache identity](../../spec/caching/action-cache-identity.md)(entryの意味)。実装: `src/40_codec.u`、`src/50_store.u`。仮置きであり、確定ではない。

## 配置

```text
<root>/cas/<digestの先頭2文字>/<digest(hex)>            # 不変のblob
<root>/action-cache/<keyの先頭2文字>/<key(hex)>         # ActionResultの符号化
<root>/plan-cache/compile/<key(hex)>                    # BUILD.uのbundle
<root>/plan-cache/instantiation/<key(hex)>              # targetsの評価結果と読み取り集合
<root>/plan-cache/tmp/                                  # compileの作業directory
```

## 規則

- **書き込み**: 一時directoryに書き、`rename`で置く。読み手が、途中の内容を見ない。
- **CASの`get`**: 内容のdigestを検証する。一致しなければ、破損として、失敗する。
- **Action Cacheの`lookup`**: entryが指す出力(stdout、stderrを含む)が、すべてCASにある場合だけ、hitとする。1つでも欠ければ、missとする。
- **Action Cacheの`store`**: entryが完全なら、書かない(先勝ち)。出力が欠けた不完全なentryは、置き換える。
- **符号化**: ActionResultは、長さ付きの欄を並べた形式(正規のkeyの材料と同じ符号化の部品)で書く。先頭に、種類の印を置く。`Value.load`は型を検査しないため、cacheのfileには使わない。

## 既知の制限

- 「存在を確認してから`rename`する」ため、複数のprocessが同時に同じkeyを書くと、先勝ちが厳密には保たれない。複数のclientが同じstoreを使う段階で、排他(lockや、`link`による作成専用の書き込み)を設ける必要がある。
- file全体をメモリに読み込む。大きなfileは、分割して扱う必要がある(未実装)。
