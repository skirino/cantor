# UCM と実行 runtime

## 目的と scope

この spec は、Unison source の parse / typecheck / compile に必要な frontend と、compile 済み program の実行に必要な runtime の責務を分ける。dynamic な Unison source load と、worker への既存の code transport を同一の仕組みとみなさないことも要件とする。

## モデル

Unison source の parse / typecheck / compile には UCM 相当の frontend が必要である。一方、compile 済み program の実行には UCM は不要である。UCM で `.uc` へ compile して `unisonrt` で実行する方法と、bundle によって self-contained executable を作る方法がある。

```text
開発 / compile 環境
  UCM 相当の frontend
    ↓ compile / bundle
build tool / execution worker
  Unison runtime（UCM なし）
```

言語依存 target の多くを外部 discovery で作る構成なら、query ごとに全 BUILD 相当 file を Unison source として UCM へ投入する必要はない。UCM は主に engine、worker、Unison 製 rule の開発・compile に使う。

## 要件・制約

build tool / worker の実行を UCM や UCM codebase への暗黙のアクセスに依存させない。bundle は現状 experimental とされているため、利用前に動作確認を必要とする検証対象であり、確定した実行基盤とは扱わない。

query 時に必要な `BUILD.u` 等の source を選び、parse / typecheck / compile する処理は source frontend の責務である。これに対し、serialized root 値と参照される term / type の依存 closure を storage から取得し、worker が deserialize する処理は code transport の責務である。後者を利用しても、未処理の Unison source の package 解決や typecheck が自動的に行われるとは仮定しない。code transport の詳細は [definition loading](../distribution/definition-loading.md) に委ねる。

## 未決事項

UCM source frontend との統合を CLI、MCP、薄い Haskell adapter のどれで実現するかは未決である。source layout に応じて必要な package 依存だけを frontend へ渡す方式も、lazy load 要件とあわせて確認する必要がある。

`unisonrt` / bundle の動作、runtime / serialize format の互換性は実験対象である。なかでも UCM なしで unknown definition の補填と deserialize をどこまで通常の Unison library で構成できるかは、code transport 側の重要な未検証前提であり、source frontend の結論から代用しない。

## 参考

調査時点の参考 version は Unison 2.0.2 とする。

- [`unisonrt` README](https://github.com/unisonweb/unison/blob/release/2.0.2/unison-runtime/unisonrt/README.md)
- [Unison projects](https://www.unison-lang.org/docs/projects/)
- [UCM commands](https://www.unison-lang.org/docs/ucm-commands/)
