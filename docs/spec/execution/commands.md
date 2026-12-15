# 利用者向けのコマンド

## 目的とscope

cantor-buildが利用者へ提供するコマンドの、初期の範囲を定義する。名前やoptionの具体形は[design](../../design/README.md)で決める。

## 初期のコマンド

初期は、次の三つに限る。

- **`build`**: 指定したtargetの既定の出力を作る。結果の返し方は[buildの成果物と結果の報告](build-results.md)に従う。
- **`test`**: 指定したtargetのtestを、必要な出力を作った上で実行する。結果の報告は同じspecに従う。
- **`query`**: graphに関する情報を得る。[read-only query](../planning/graph-validation.md)であり、buildのActionは実行しない。

## 範囲外

次は、初期のコマンドに含めない。必要になった時点で追加する。

- `run`(buildした実行可能fileを実行する)
- `clean`(localの出力やcacheの削除)
- toolchainなどの事前取得

他のspecは、上の三つを前提にしてよい。範囲外のコマンドを前提にする記述を、新たに加えない。
