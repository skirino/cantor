# Rules for paths and labels

## Purpose and scope

This spec defines the handling of case and Unicode for paths (source files, outputs, files in an ArtifactTree) and labels. The reason is that the file systems differ between the supported platforms macOS arm64 and Linux x86_64 (the default file system of macOS is case-insensitive, and its Unicode normalization form also differs from Linux).

## Rules

- A path and a label are **case-sensitive UTF-8 strings**.
- If paths that differ only in case are in the same input tree or the same output, it is an **error on every platform**. This avoids a configuration that does not work on macOS passing only on Linux.
  - The same rule applies when the repository's sources contain files that differ only in case ([source snapshot](source-artifacts.md)).
- Paths that differ only in the Unicode normalization form (for example `é` as one code point and as `e` plus a combining accent, or a kana with a dakuten written composed and decomposed) are treated like paths that differ only in case: the same place on macOS, different places on Linux, so it is an **error on every platform** in the same cases.
- Unicode normalization is not performed inside the model (the bytes are handled as they are). When the file system returns names in a different normalization form (macOS), they are restored to the original form at read time.
- The concrete method is decided in the [design](../../design/execution/action-spec.md).

## Canonical repository-tree comparisons

These folding rules apply both to the contents of an ArtifactTree and to the canonical repository-relative paths defined for [Action inputs and outputs](../execution/action-semantics.md#canonical-repository-relative-paths). They do not change the stored spelling of a path or its content-processing rules.

- In each directory of the source snapshot or virtual repository tree, child names that differ only by case or Unicode normalization are a collision on every platform, irrespective of whether the children are sources, generated files, ArtifactTrees, subpaths, or implicit parent directories needed to reach them.
- Canonical-path equality and ancestor/descendant tests use the same comparison for each path component. This applies when checking output uniqueness, existing repository files and directories, nested packages, and ArtifactTree input separation.
- A new output whose path introduces a directory differing only by case or Unicode normalization from an existing or generated sibling directory is invalid. Sharing a directory whose spelling is identical is allowed when the other [output path rules](../planning/graph-validation.md#output-identity-and-path-validation) are satisfied.
- Comparison is per path component and directory; unrelated equal basenames in different directories are not a collision. Content digests do not make a folded path collision acceptable.
