# Reuse of graph validation between sessions: design

Corresponding specs: [graph validation](../../spec/planning/graph-validation.md),
[graph freezing](../../spec/planning/graph-freezing.md),
[resident engine](../../spec/planning/resident-engine.md) and the
[instantiation cache](../../spec/caching/instantiation-cache.md). Follows the exclusion in the
[resident engine design](resident-engine.md) (cantor-bi7e).

**Decision: not adopted. The resident engine keeps validating every session afresh.** A complete reuse
boundary exists and is described here, but it saves nothing worth having. No spec change is needed, and
the spec's question whether to reuse stays open on its side.

## What validation consists of

| Part | Inputs | Reads the repository |
| --- | --- | --- |
| Target checks (dependencies, references, items, tree separation by declared form) | the targets of the closure and those they refer to | no |
| Cycles | the dependency edges of the closure | no |
| Output identity (overlap, folded spelling) | every declaration of the packages touched | no |
| Output paths against sources | the declarations, the directory entries on the way to each output | yes |
| Nested-package boundaries | the declarations, `BUILD.u` / `DISCOVER.json` at each step of an output path | yes |
| Tree separation by real form | the source inputs of the closure | yes |

## The boundary, if it is ever wanted

### Identity of the values

Only values that the engine retains can be named cheaply: each admitted, immutable package declaration set
(cantor-2plo) gets a handle that is never reused in the process. A handle stands for everything the
instantiation entry was admitted by (definitions, configuration, discovery results, read set). Nothing is
persisted and no new cache identity is introduced. Without retained values there is no such name, and
hashing the encoded targets would cost what the checks cost.

The release of cantor-build, the checkout and its file system are already fixed by the engine key.

### Pure parts: not retained

They are functions of values in memory, and linear. They are recomputed, which also covers what does not
decompose by package: cycles, references into other packages and folded spellings across packages.

### Repository part: one fragment per package

```text
FragmentKey   = (package, handles of its declarations and of every package its source references pass
                through, labels of its targets that are in the closure)
Fragment      = observations; recorded only when no problem was found

Observation
  RootIsLink                       -> Bool
  Entries(dir, folded segment)     -> [(exact name, is link, is directory)], or dir is not a directory
  Marker(path/BUILD.u | DISCOVER.json) -> exists
  SourceForm(path)                 -> missing | file | directory
```

`Entries` records only the names that fold to the segment asked for, so an unrelated file in the same
directory does not invalidate, while a new spelling variant does. Absent paths are observations too.

- **Admission**: every observation is made again, through the session's source-snapshot journal, and must
  be equal. They then take part in the end-of-build check like any first read.
- **Composition**: the problems of a build are those of its fragments and of the pure parts. Fragments hold
  no cross-package state.
- **Dynamic additions and discovery**: an added batch changes the declarations of its packages, hence their
  keys. The union of a package's declarations is validated as one; two fragments that succeeded for parts
  of it are never merged. A frozen part is not revisited.
- **Sessions**: a fragment is immutable. A session's graph, promises and journal are its own.
- **Frozen graph**: not retained. It is maps over the target values, and building them is cheaper than
  deciding whether an old one applies.

## Why it is not adopted

- Admission of a repository fragment repeats all its observations, and the observations are the cost: the
  computation over them is a few lookups. The spec allows no shortcut through watching
  ([spike](../../development/spikes/filesystem-watching.md)).
- The pure parts are cheap: `query validate` took about 0.1 s more than `query targets` for 300 packages
  (900 targets), all parts together.

The repository part can be expensive, for a reason that reuse would not remove. Listing the symbolic links
of a directory starts a `find` process, once per directory entered. With 100 packages whose outputs go into
an existing subdirectory, `query validate` took 0.76 s more than `query targets`, against 0.07 s when they
go beside the sources (dev build of 90277d8, median of 7, load 15 to 25, so rough). A build validates twice,
before and after. That is to be made cheaper in validation itself (one process for many directories, or
none), which helps the non-resident route as well.

Reconsider only if, with that fixed, validation is a noticeable part of a cached build **and** most of it is
in the pure parts.

## Tests required before any reuse

Each case compares a session that admits retained fragments with a fresh one; both must report the same.

- cold and warm parity, for success and for every kind of problem;
- a source file or directory appears at an output path, at an ancestor of it, or with a spelling that only
  folds to it (source / output collision);
- a parent becomes a symbolic link or a non-directory; the listing of a parent changes in a related and in
  an unrelated name; the repository root becomes a link;
- a previously absent path is created; a `BUILD.u` or `DISCOVER.json` appears below an output (nested
  package);
- a source input changes between file and directory;
- an edit of a definition, configuration or discovery result that the fragment depends on, and of one that
  it does not;
- a dynamic addition that collides with a retained declaration of its package;
- two concurrent sessions that see different states of the same path;
- an edit after admission and before the build ends fails the build.
