# hermeticity: remote / typed transport以外に必要な規約

## 目的とscope

この領域は、実行環境・入力をbuild system側で制御するための規約と、opaqueなUnison objectの信頼境界を定義する。

## 脅威モデル

防ぐ対象は、**意図しない副作用と未宣言の入力**である。たとえば、Actionが宣言していないhost fileや環境変数、networkを暗黙に使うこと、worker固有のpath(一時領域、cacheの位置)がActionに見えることである。hostnameや時刻などの混入は、build systemは防がず、rule作者の責務とする([入力隔離](input-isolation.md))。

**悪意のあるActionの実行を防ぐことは、この領域のscopeに含めない。** 悪意のあるrule、tool、Actionがbuildに入り込むことを防ぐのは別のレイヤー(code review、dependencyやtoolchainの供給元の管理、アクセス制御など)の責務である。Bazel等の一般的なbuild systemと同じ位置づけをとる。

このため、OS sandbox / containerに求める強度は、悪意のあるprocessの封じ込めではなく、宣言外の入力へのアクセスを遮断または検出できることである。具体的な機構はplatformごとに選んでよい([対応platform](../execution/platform.md))。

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

- [network取得とtoolchainの入手](network-fetch.md): networkなしが既定のsandboxと、checksum指定の取得Action、network許可のAction key反映。
- [Action入力と実行環境の隔離](input-isolation.md): toolchain、container、environment、入力tree、network、worker固有状態の制御。
- [opaqueなUnison objectとOS sandboxの信頼境界](trust-boundary.md): Unison objectのdeserializeと外部processの制御に関する未検証事項。
