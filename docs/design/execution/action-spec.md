# ActionSpec / ActionResult の構成

対応する spec: [Action semanticsとREAPIとの境界](../../spec/execution/action-semantics.md)

満たす要件: 外部実行と Action Cache のために、local / remote で共通の Action 表現を持つ。

```text
ActionSpec
  command argv
  input root digest
  declared output paths / ArtifactTree
  environment / cwd
  platform / worker requirements
  timeout
  executor / tool identity
  execution / cache policy

ActionResult
  exit status
  output digests
  stdout / stderr reference
  execution metadata
```

## 未整理の論点

- plan 時の `ActionSpec` は入力を Artifact 参照で持ち、`input root digest` は上流 Action の実行後にしか確定しない。graph 確定時の値と、実行直前に解決した値(Action key と broker へ渡す対象)を別の型・名前にするか決める。
- [汎用 Action と Provider の API 形](../model/provider-and-action.md)の `ActionSpec` の field 列挙との統合。
- 「Action IR」「Action object」との関係の整理。
