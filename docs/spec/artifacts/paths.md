# pathとlabelの規則

## 目的とscope

path(source file、出力、ArtifactTreeの中のfile)とlabelの、大文字・小文字とUnicodeの扱いを定義する。対応platformのmacOS arm64とLinux x86_64で、file systemの性質が異なるためである(macOSの既定のfile systemは、大文字・小文字を区別せず、Unicodeの正規化の形式もLinuxと異なる)。

## 規則

- pathとlabelは、**大文字・小文字を区別する、UTF-8の文字列**とする。
- 大文字・小文字だけが異なるpathが、同じ入力のtreeや、同じ出力にある場合は、**どのplatformでもerror**とする。macOSで動かない構成が、Linuxだけで通ることを避けるためである。
  - repositoryのsourceで、大文字・小文字だけが異なるfileがある場合も、同じ規則に従う([source snapshot](source-artifacts.md))。
- Unicodeの正規化は、modelの中ではしない(byte列のまま扱う)。file systemが正規化の形式を変えて返す場合(macOS)は、読み取り時に、元の形へ戻して扱う。
- 具体的な方法は[design](../../design/execution/action-spec.md)で決める。
