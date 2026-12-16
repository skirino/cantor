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
  network access policy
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

- spec では、plan 時の `ActionSpec`(入力は Artifact 参照)と、実行時に入力を digest へ解決した値(Action key と Action object の元)を区別する。これらを別の型・名前にするか、同じ型の状態違いにするか決める。
- [汎用 Action と Provider の API 形](../model/provider-and-action.md)の `ActionSpec` の field 列挙との統合。
- 「Action IR」「Action object」との関係の整理。

## 出力の属性とdigest(未決)

実行権限、symlink、mtimeなど、出力fileの属性のうちdigestへ含めるものと、その正規化の方法は未決である。specは[出力の検証](../../spec/execution/action-semantics.md)で、宣言した出力が無ければ失敗、宣言していない出力は回収しない、とだけ定めている。

## ArtifactTreeの部分pathの表現(未決)

[ArtifactTreeの部分path](../../spec/artifacts/artifact-tree.md#artifacttreeの部分path)の型の形と、digestへの解決方法(tree manifestからの部分path抽出など)は未決である。

## sandbox内のpathの表現(未決)

[sandbox内の入力と出力のpath](../../spec/execution/action-semantics.md#sandbox内の入力と出力のpath)の具体形は未決である。生成された出力の名前空間の接頭辞、targetとoutput名からのpathの組み立て、入力を(path, Artifact)の組で宣言する型の形を決める。Bazelでは、生成された出力が`bazel-out/<configuration>/bin/<package>/<name>`に置かれる。toolchainがsandbox内の任意のpathで動くか(relocatable)は[toolchainの入手](../hermeticity/toolchain.md)で確認する。

## 入力の保護の実現(未決)

[入力の保護](../../spec/execution/action-semantics.md#入力の保護と書き込み可能な場所)の実現方法は未決である。read-onlyのmount、copy-on-write、書き込み時のcopyなどを、platform(Linux、macOS)ごとに比較する。

## 固定する環境変数の一覧(未決)

[Actionが見る環境](../../spec/hermeticity/input-isolation.md#actionが見る環境)で固定する変数の一覧(`TMPDIR`、`HOME`など)と、その値を決める。

## pathの大文字・小文字とUnicode(未決)

[pathとlabelの規則](../../spec/artifacts/paths.md)の実現方法は未決である。大文字・小文字だけが異なるpathの衝突の検出と、macOSでUnicodeの正規化の形式が変わったpathを元の形へ戻す方法を決める。
