# rule library の固定と取得: design

対応する spec: [rule libraryの入手](../../spec/build-sources/rule-libraries.md)

満たす要件: rule library を Unison Share から入手し、固定した版だけを使う。固定した内容と違うものは使わない。
調査の結果は、[spike](../../development/spikes/rule-library-pinning.md)。

## 決定

- **固定の単位**は、Share の release(`@unison/base/releases/3.0.0`)である。`latest`や branch 名では固定しない。
- **記録の場所**は、リポジトリの設定 file `cantor.toml` の`[libs]`表である。UCM の codebase(repository の外の SQLite)は、派生物として扱い、記録からいつでも作り直せる。
- 記録は、(release の path, namespace の hash)の組である。hash は、`history lib.<name>`が出す、library の namespace の hash で、内容から決まる。

```toml
[libs]
"@unison/base/releases/3.0.0" = "#ugkffbq8v0"
```

## 動き(frontend が、`BUILD.u`を compile する前)

1. `[libs]`の各項目について、codebase に`lib.<user>_<project>_<version>`があるか調べる。無ければ、`lib.install <release>`する(取得は、plan 側の処理であり、Action ではない)。`lib.install`は、入っていれば何もしないため、毎回行ってよい。
2. 入っている library の namespace hash を、`history`で読み、記録と照合する。違えば、使い方の error とする(`library <release> in the codebase has hash X, cantor.toml pins Y`)。
3. 照合を通らない限り、compile しない。UCM は、不一致を検出しない(spike)ため、これが唯一の検査になる。
4. 版を更新するときは、利用者が、`cantor.toml`の項目を書き換える(新しい hash は、初回の`lib.install`の後に、error 文が示す)。

## 未決・今後

- 記録された hash を、利用者が手で調べずに済む操作(`cantor lib add <release>`のような)。
- frontend の codebase と project/branch の決め方(今は、開発用の codebase を流用している)。実装は、これに依存するため、別の issue にした。
- Share 以外の置き場、認証。
