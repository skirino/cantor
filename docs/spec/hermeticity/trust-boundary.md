# opaqueなUnison objectとOS sandboxの信頼境界

## 目的とscope

Unison objectをdeserializeするworkerと、compiler / test等の外部processそれぞれに必要な信頼境界を区別する。workerはcodeを配布・実行せず、deserializeするのはデータ(Action object)とその型定義である。

## 脅威モデル

防ぐ対象は意図しない副作用であり、悪意のあるcodeやActionが入り込むことの防止は別のレイヤーの責務とする([hermeticity](spec.md))。この前提で、以下の信頼境界を区別する。

## モデル

`Target<P>`やopaque Unison objectの型が復元できることは、Actionが読むfile、環境変数、network、host pathを制限したことにはならない。Unisonの`Build`相当abilityによるplan構築の構造化も言語内の制約であり、OS security sandboxではない。

workerはobject storageから取得したopaqueなデータをdeserializeし、自身のcodeで実行する。一方、compiler / test等の外部processにはfilesystem、実行権限、network等のOS側の制御が必要である。これらは異なる信頼境界である。

typed transportやreferenceのdigest検証だけで、deserializeするデータや補填する型定義の安全性、全ての副作用は保証されない。逆に、Hermit等の実行policyによる時刻・乱数・thread schedule等の制御も、security boundaryやhost file / networkの隔離を単独で実現しない。

## 未検証事項

- workerが取得・deserialize時に、破損や取り違え(意図しない不整合)を検出するために何を検証するか。
- 意図しない副作用を防ぐという水準で、worker processと外部processの実行に、それぞれどの隔離機構を適用するか。
- broker / storageの認証・権限と、Actionが要求する資源制限をどう結び付けるか。
- sandbox非対応のsyscall /実行形態をどう扱うか、性能とcoverageが実workloadに十分か。
- deterministic / chaos executionの対応範囲と性能。

具体的な隔離機構の選択、deserialize時の検証手順、失敗時の挙動は未決である。
