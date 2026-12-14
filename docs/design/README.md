# design

spec(what)を実現するための方法(how)を置く。API の形、型・field 構成、実行形式、backend 候補、実装上の選択肢など。

## 運用ルール

- spec は what だけを書く。実現手段が必要になったら design に書く。
- 依存は design → spec の一方向。spec から design へはリンクしない(例外: spec 側の「実現方式は design を参照」という案内のみ)。
- `design/` は `spec/` と同じ領域ディレクトリ構成にし、各文書の冒頭に対応する spec と満たす要件を書く。
- design は spec の確定後に議論・精査する。それまでは仮置きの記述を許容する。
- bd の `--spec-id` は spec を指す。design は spec の根拠にならない。
