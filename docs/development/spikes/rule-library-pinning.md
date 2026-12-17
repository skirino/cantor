# Spike: rule libraries from Unison Share, and where the pin lives

Issue: cantor-dr5. UCM release/2.0.2 (2026-11-22), experiments on 2026-12-17 in a scratch codebase.

## What was checked, and what came out

| Question | Result |
| --- | --- |
| How is a library installed? | `lib.install @unison/base/releases/3.0.0` copies the release into the branch as `lib.unison_base_3_0_0`. The version is part of the name. |
| What does `releases/latest` do? | It is resolved when the command runs, to a concrete release (it installed `8.2.1` as `lib.unison_base_8_2_1`). So the pin is the installed name, not the word `latest`. |
| Can two versions coexist? | Yes: `lib.unison_base_3_0_0` and `lib.unison_base_8_2_1` side by side (6897 terms vs 9347 terms). |
| Is installing again safe? | Yes. `lib.install` of an installed release says "already installed as lib.unison_base_3_0_0. I didn't install it again." |
| Is there a content hash per library? | Yes. `history lib.<name>` prints the namespace hash (`#ugkffbq8v0` for base 3.0.0, `#5tjrabn4e5` for base 8.2.1). It is content-addressed: the same release gives the same hash, and a new branch of the project keeps it. |
| Where does UCM keep the pin? | Only in the codebase (`<codebase>/.unison/`, a SQLite database), inside the project branch. UCM writes nothing into the repository: there is no lock file. |
| What happens on a mismatch? | UCM never checks. If the library in the branch differs from what a team member expects, UCM compiles against whatever is there. Detecting a mismatch is up to the build tool. |
| `lib.install @unison/base` without a release | Installs the library under the short name `lib.base` (this is what `scripts/dev.sh` does for its template codebase). Version unknown: not a pin. |

## Consequences for cantor-build

1. "Treat the UCM project state as a reproducible input of the repository" cannot be done by committing a file: the state is a binary database outside the repository, and it is shared by every project in that codebase.
2. The build tool has to record the pin itself, in the repository, and check it against the codebase. A cheap, strong check is the namespace hash, which `history` gives.
3. The codebase is derived state, as it is already for `src/*.u` in this repository's own development: it can be recreated from the repository's records (`lib.install` of the recorded releases is idempotent), after which the hashes must match.

The decision and the shape of the record are in `docs/design/build-sources/rule-libraries.md`.

## Not checked

- Authentication (private Share projects) and other registries: out of scope, as in the spec.
- Behaviour when Share is unreachable: the codebase keeps installed libraries, so a build with all pinned libraries installed does not need the network (consistent with the spec).
- Pulling a namespace by hash instead of by release (`pull #hash`): not tried; releases are the unit of pinning for now.
