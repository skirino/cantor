# 対応platform

## 目的とscope

build tool、execution worker、Actionの実行が対象とするplatformと、platformごとの制約を定義する。

## 初期のtarget

初期に動作をtargetとするplatformは次の二つである。

- macOS arm64
- Linux x86_64

対応platformは広いほうが望ましいが、上記以外は初期の要件にしない。

## 要件・制約

- build toolとexecution workerは、それぞれ上記のplatformで動作できなければならない。
- 特定のplatform上のActionは、`ActionSpec`の`platform / worker requirements`により、適合するworkerへ割り当てる。build toolとworkerのplatformが異なる構成(例: macOS arm64のbuild toolからLinux x86_64のworkerへ依頼する)も許す。
- platformはAction keyに反映する。異なるplatformの出力を同一視しない。
- [Hermitによるdeterministic / chaos実行](../determinism/hermit.md)は、Hermitの制約によりLinux x86_64のworkerでのみ使える。macOS arm64では`Normal`のみとする。

## 未決事項

- Unison runtime(`unisonrt`、bundle)が上記platformで利用できる範囲の確認。
- [入力隔離](../hermeticity/input-isolation.md)の手段(container、OS sandbox)のplatformごとの違い。特にmacOS arm64上のworkerで、どの手段で隔離するか。求める水準は[脅威モデル](../hermeticity/spec.md)に示す、意図しない副作用の防止である。
- local executionをmacOS arm64で行う場合の、Linux向けcontainer image(digest固定)の扱い。
