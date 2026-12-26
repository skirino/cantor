# Spike: protecting a volunteer worker's owner from Actions on macOS (cantor-7uw6)

Question: what an Action can reach beyond files under the current profile (`(allow default)` with reads of `/Users` and other places denied), and whether denying Mach lookups closes it without breaking tools.

macOS 26 (Darwin 25.5), arm64. The probes ran under `sandbox-exec` with small profiles of their own, not through a worker.

## Results

| Probe | `(allow default)` | `(deny mach-lookup)` | the same, allowing `com.apple.system.opendirectoryd.libinfo` |
|---|---|---|---|
| `security list-keychains` (reaches the security service) | succeeds | fails | fails |
| `id -un` (user name lookup) | succeeds | fails | succeeds |
| `cc`, `c++` with threads, run of the built binary | not run | succeed | `cc` and run succeed |
| `python3` with a child process; `getaddrinfo("localhost")` | not run | succeed | succeed |
| `swiftc` and run | not run | succeed, but the user name is empty | not run |
| `git init` and `add`, `make`, `ucm version` | not run | not run | succeed |

- Under the current profile an Action can talk to system services by Mach IPC.
- Denying lookups by default, with the directory service allowed, kept every tool tried working.

## Not checked

- Whether a Keychain item can be **read** from an Action. It needs a dummy item registered in the owner's Keychain, which needs the owner's consent.
- Which other services real builds need (code signing, `xcrun` with Xcode, notarization, linkers of other toolchains), and name resolution of remote hosts for Actions with network access.
- The same profile applied by the worker (with launchd containment, early publication and the recovery service).
- A dedicated OS user: creating it needs administrator rights, and Action jobs are bootstrapped into `gui/<uid>`, which a user without a login session does not have.

## Recommendation

Add `(deny mach-lookup)` with an allow list that starts with the directory service to the Action profile, for every Action on macOS rather than only volunteer ones, so that a build does not depend on where it runs. Because an Action that uses another service would start to fail, this is a change of behaviour to decide, and to try first on the builds that matter. A dedicated user remains the stronger boundary and is independent of it.

## Decision and follow-up (2026-12-26)

The denial was added to the profile of every Action on macOS; a dedicated OS user was left for when volunteer workers are built (cantor-z6ha).

- A dummy Keychain item, added with `security add-generic-password` and removed afterwards, could **not** be read by `security find-generic-password` under the old profile or the new one, also when the keychain file was named: presumably because `/Users` cannot be read. Only the `security` tool was tried, not a program that calls the Keychain APIs.
- `curl` and name resolution work under the new profile. A client that verifies certificates through the system (`nscurl`) fails unless `com.apple.trustd.agent` can be looked up, so Actions with network access are allowed that one service.

