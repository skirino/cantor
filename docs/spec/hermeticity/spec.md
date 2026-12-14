# hermeticity: remote / typed transport以外に必要な規約

## 目的とscope

この領域は、実行環境・入力をbuild system側で制御するための規約と、opaqueなUnison objectの信頼境界を定義する。

## 共通原則

Actionをremoteで実行し、Unisonの型付きobject transportを使っても、それだけではhermeticにならない。次の責務を区別する。

```text
reference protocol / remote worker
  = 値・Artifactの受け渡しと実行場所の仕組み

hermeticity
  = 宣言したtoolchain / inputs / environment等から
    実行へ入る情報を制御するbuild system側の規約

OS sandbox / container
  = worker内部のprocessが触れられるfilesystem・network等の境界
```

これらは関連するが互いに代替しない。[deterministic / chaos実行](../determinism/spec.md)もhermeticityやOS sandboxの代替にはしない。

## 子spec

- [Action入力と実行環境の隔離](input-isolation.md): toolchain、container、environment、入力tree、network、worker固有状態の制御。
- [opaqueなUnison objectとOS sandboxの信頼境界](trust-boundary.md): Unison objectのdeserializeと外部processの制御に関する未検証事項。
