# UCM と実行 runtime の実現方式

対応する spec: [UCM と実行 runtime](../../spec/build-sources/ucm.md)。満たす要件: UCM をコンパイラとして使い、code bundle を build tool の process で評価する。

調査の記録: [UCM frontend の統合の方式](../../development/spikes/ucm-integration.md)、[Unison の機能の調査](../../development/spikes/unison-capabilities.md)。

## 方式

```text
source(BUILD.u、rule library)
  ↓ UCM(別 process)で typecheck し、定義の closure の code を直列化
code bundle(Code.serialize 4 で直列化した code と、値)
  ↓ build tool の process が、Code.cache_ で読み込む(UCM なし)
process 内で評価(Provider の値は、型付きのまま受け渡す)
```

- UCM は、`ucm run.file` などで、bundle を作る program を実行する(約 3 秒。source が変わったときだけ)。
- build tool は、`Value.deserialize`、`Code.deserialize`、`Code.cache_`、`Value.load` で、bundle を読み込む。
- bundle は、定義の closure の hash と UCM の版で cache する。
- 測定(定義 289 個、json と http の一部を含む closure): bundle 約 140KB。読み込みと 1 回の評価で 0.11 秒。評価 1000 回で 0.15 秒。

## 型の照合(未決)

`Value.load` は、読み込む型を呼び出し側が宣言し、実行時には検査しない(型を取り違えると、誤った値が返る)。bundle に期待する型の印(型の hash や版)を含め、読み込む前に照合する方法を決める。

## 代替の方式

- **`.uc` を compile して `unisonrt` で起動する**: 約 1.6 秒で compile し、起動は process ごとに約 0.13 秒。複数の target をまとめて評価する必要がある。`.uc` は、compile した UCM の版でしか動かない。D に問題が見つかった場合の代替とする。
- **評価ごとに UCM を起動する、または `ucm mcp` を使い回す**: 約 1 秒、または約 0.6 秒。遅い。

## 実行形式

worker の実行形式として、`.uc` を `unisonrt` で実行する方法と、`ucm bundle` による self-contained executable(約 24MB、起動約 20ms)がある。bundle は現状 experimental とされているため、利用前に動作確認が必要である。

## 未決

- bundle の起点の粒度(target ごとか、package ごとか)。
- 数千個の定義での、bundle の大きさ、`Code.cache_` の時間とメモリ。
- bundle を作る program の形(UCM のどのコマンドで、どの定義を起点にするか)。

## 参考

調査時点の参考 version は Unison 2.0.2。

- [`unisonrt` README](https://github.com/unisonweb/unison/blob/release/2.0.2/unison-runtime/unisonrt/README.md)
- [Unison projects](https://www.unison-lang.org/docs/projects/)
- [UCM commands](https://www.unison-lang.org/docs/ucm-commands/)
