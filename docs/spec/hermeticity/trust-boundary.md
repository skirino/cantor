# opaqueなUnison objectとOS sandboxの信頼境界

## 目的とscope

Unison objectをdeserializeするworkerと、compiler / test等の外部processそれぞれに必要な信頼境界を区別する。workerはcodeを配布・実行せず、deserializeするのはデータ(Action object)とその型定義である。

## モデル

`Target<P>`やopaque Unison objectの型が復元できることは、Actionが読むfile、環境変数、network、host pathを制限したことにはならない。Unisonの`Build`相当abilityによるplan構築の構造化も言語内の制約であり、OS security sandboxではない。

workerはobject storageから取得したopaqueなデータをdeserializeし、自身のcodeで実行する。一方、compiler / test等の外部processにはfilesystem、実行権限、network等のOS側の制御が必要である。これらは異なる信頼境界である。

typed transportやreferenceのdigest検証だけで、deserializeするデータや補填する型定義の安全性、全ての副作用は保証されない。逆に、Hermit等の実行policyによる時刻・乱数・thread schedule等の制御も、security boundaryやhost file / networkの隔離を単独で実現しない。

## 未検証事項

- どのserialized value / definitionをworkerが信頼し、取得・deserialize時に何を検証するか。
- worker processと外部processの実行に、それぞれどのOS sandboxを適用するか。
- broker / storageの認証・権限と、Actionが要求する資源制限をどう結び付けるか。
- sandbox非対応のsyscall /実行形態をどう扱うか、性能とcoverageが実workloadに十分か。
- deterministic / chaos executionの対応範囲と性能。

具体的なsandboxの選択、deserialize時の検証手順、失敗時の挙動は未決である。
