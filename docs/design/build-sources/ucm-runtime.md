# UCM と実行 runtime の実現方式

対応する spec: [UCM と実行 runtime](../../spec/build-sources/ucm.md)

## 実行形式

UCM で `.uc` へ compile して `unisonrt` で実行する方法と、bundle によって self-contained executable を作る方法がある。bundle は現状 experimental とされているため、利用前に動作確認が必要である。

```text
開発 / compile 環境、および build tool(Unison 製 build 定義の load)
  UCM 相当の frontend
    ↓ compile / bundle
execution worker
  Unison runtime（UCM なし）
```

言語依存 target の多くを外部 discovery で作る構成なら、query ごとに全 BUILD 相当 file を UCM へ投入する必要はない。Unison 製 build 定義を query 時に load する場合、build tool は UCM を実行時に使う。

## 未決

- UCM source frontend との統合を CLI、MCP、薄い Haskell adapter のどれで実現するか。
- `unisonrt` / bundle の動作、runtime / serialize format の互換性。

## 参考

調査時点の参考 version は Unison 2.0.2。

- [`unisonrt` README](https://github.com/unisonweb/unison/blob/release/2.0.2/unison-runtime/unisonrt/README.md)
- [Unison projects](https://www.unison-lang.org/docs/projects/)
- [UCM commands](https://www.unison-lang.org/docs/ucm-commands/)
