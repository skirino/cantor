# Target fingerprints

## Purpose and scope

A target fingerprint is a value that tells whether what a target builds may differ between two source trees, without building the target. A typical use is continuous deployment: record the fingerprint of what was deployed, and deploy again only when the current source tree gives a different one.

This document defines what the fingerprint guarantees and what it covers. It does not cover how it is computed or encoded, or how deployments are recorded.

## Guarantee

A fingerprint belongs to one target, under one [configuration](../execution/platform.md#structure-of-the-configuration) and one source tree.

- **Equal fingerprints** mean that the target's default outputs are defined by the same Actions over the same inputs, at the same paths. If the Actions that produce generated inputs give the same results, a build of one tree has the same [Action keys](../caching/action-cache-identity.md) as a build of the other.
- **Different fingerprints** mean that the outputs may differ. They do not mean that the outputs do differ. A change that alters an input but not the built result still changes the fingerprint. To compare what was actually built, compare output digests.
- **No answer is better than a wrong one.** If a fingerprint cannot be determined, the operation fails. It never returns a value that could compare equal to an earlier one.

The guarantee rests on the same assumptions as the Action Cache. What an Action reads without declaring it as an input, for example what a [network-allowed fetch](../hermeticity/network-fetch.md#two-forms-of-fetch-action) obtains without a pin (such as a base image referred to only by a mutable tag), is not covered by the fingerprint.

## What a fingerprint covers

The fingerprint of a target covers:

- every Action that the default outputs depend on, directly or transitively, with every item that [enters its Action key](../caching/action-cache-identity.md#items-in-the-key);
- the content of every source input of those Actions, and of every source Artifact that is itself a default output;
- the form and path of each default output, including aliases;
- the identity of the fingerprint's own definition, so that values computed under different definitions never compare equal.

The content digest of a generated input is not known before its producer runs. The fingerprint therefore identifies a generated input by what produces it and by which of the producer's outputs it is.

It does not cover:

- anything that does not enter an Action key, such as timeouts, resource requests, and broker or cache settings;
- test declarations, and Actions or sources that only tests use;
- declarations, definitions and files that change none of the items above, such as a comment in `BUILD.u`, an unrelated target in the same package, or a dependency that contributes no input.

## Requirements and constraints

- The same source tree, configuration and [cantor-build version](../build-sources/settings.md#pinning-the-cantor-build-version) give the same fingerprint at every checkout location and on every machine with the same [base environment](../execution/platform.md#base-environment). A difference in user settings or per-run options changes it only as far as it changes the items above.
- Machines with different base environments, such as different versions or builds of macOS, give different fingerprints, because the base environment enters the Action key. For a target that depends on a [host-pinned Action](../language-rules/spec.md#host-and-target-actions), the host platform has to be the same too.
- Computing a fingerprint does not run the Actions that build the target.
- [Dynamic graph expansion](dynamic-graph.md) is the exception. A target that depends on an expansion has no fingerprint until the expansion is evaluated, so the operation evaluates it, which runs the Actions that produce the expansion's inputs. The fingerprint is then that of the expanded graph. This operation is therefore not a [read-only query](graph-validation.md#read-only-queries).
- Sources are read under the same [source snapshot](../artifacts/source-artifacts.md#source-snapshot) rules as a build.
- A [target pattern](query-resolution.md#repository-root-and-labels) gives one fingerprint per matched target, identified by label, so that added and removed targets can be told apart from changed ones.

## Comparing commits

The operation works on the current source tree. The core does not depend on git or any other version-control system, so it does not accept revisions. Two commits are compared by computing the fingerprints of each and comparing them. Recording the fingerprint at deployment time avoids evaluating the old commit again.

A fingerprint says nothing about state outside the source tree and configuration, such as the state of deployed infrastructure, secrets, or variables passed to a deployment tool outside the build. A deployment that reads repository files which are not inputs or default outputs of the target is not covered either: it should deploy from the target's outputs.
