# Target fingerprints

Realizes [target fingerprints](../../spec/planning/target-fingerprint.md): a value per target that changes exactly when an item of its Action keys, a source it reads, or the form or path of a default output changes, computed without running build Actions.

## Command

`cantor fingerprint [--platform P] [--env NAME=VALUE] <label|pattern>...` writes one line per target, `<64 hex digits>  <label>`, sorted by label, to standard output. Everything else goes to standard error. Nothing is written to standard output unless every fingerprint was determined and the sources did not change while they were read.

It is a command of its own, not a subcommand of `query`, because queries are [read-only](../../spec/planning/graph-validation.md#read-only-queries) and this can run Actions (expansion anchors).

## Computation

The fingerprint is built on the Action key, so that an item added to the key is covered without a second list to maintain. Each Action that the default outputs depend on through its inputs is resolved as a build resolves it, with one difference in where input digests come from:

| Input | Digest |
|---|---|
| source file or directory | the content digest of the files, computed without storing them |
| output of an Action | a stand-in: the digest of the producer's Action key and the canonical output path |
| subpath of a source directory | the content digest of the file or directory there |
| subpath of a generated tree | a stand-in: the digest of the tree's stand-in and the subpath |
| alias | that of the original |

A stand-in carries the tree mark when the declared form (or the kind of the subpath) is a directory, like a content digest. Each kind of stand-in has its own domain separator.

The fingerprint of a target is the digest of a version tag and the canonical input-root encoding of its default outputs (canonical path, form, digest). Changing the computation changes the tag.

The producer's Action key itself contains the stand-ins of its own inputs, so the value covers the whole chain. Because the Actions are visited through input references only, test declarations and dependencies that contribute no input are not looked at.

A Function Action has the digest of its packed closure in its command. The closure is packed and digested without being published.

## Expansion

When a selected pattern covers a package with expansion points, the anchors are built as in `cantor build` (Action Cache included), and the fingerprint is computed over the expanded graph. No worker is started otherwise.

## Platform and base environment

The platform in the Action key includes the [base environment](../../spec/execution/platform.md#base-environment) identifier, and a host-pinned Action has the host's. Fingerprints are therefore comparable between machines that would produce the same Action keys: a macOS machine with another major OS version gives other values, and so does another host platform for a target with host-pinned Actions.

## Not covered by the Action key

What the computation does not see is what a build does not see either: the content an unpinned network fetch obtains.
