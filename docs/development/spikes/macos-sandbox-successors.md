# Spike: successors of sandbox-exec on macOS

Issue: cantor-r5g. Checked on macOS 26.7.3 (25G342) with the Command Line Tools SDK, 2026-12-17.

## Options

| Option | Fit for per-Action isolation | Notes |
| --- | --- | --- |
| `sandbox-exec` (SBPL profile) | Fits: a profile per Action (writable directory, read-only inputs, denied directories, network on/off) | Works on 26.7.3 (`sandbox-exec -n no-write /usr/bin/true`). The profile language is not documented as an API, and `sandbox.h` says it is deprecated and may be removed. Bazel uses it too. |
| `sandbox_init()` in a helper | Same expressiveness (it is the same engine) | Same deprecation. Only worth it if `sandbox-exec` itself disappears while the C function stays. |
| App Sandbox (entitlements) | Does not fit | Static, per signed binary. An Action needs different writable paths and a network on/off switch each time. `com.apple.security.inherit` only works for a child of a sandboxed app, and a tool with it cannot run from a terminal. |
| Endpoint Security `es_new_descendants_client` | Possibly fits: a client that sees only a process subtree and can authorize file and exec events | The function is declared in this SDK's `ESClient.h`, but Apple's documentation lists it as macOS 27.0 and later, so it cannot run on this machine. Apple DTS describes it as meant for dynamic sandboxes. Unknown: whether it can deny network access, whether an entitlement or an app bundle is needed (forum posts disagree), and what happens to descendants when the client crashes. |
| A VM or container for the macOS Actions | Does not fit | macOS Actions need macOS; Virtualization.framework guests are Linux or macOS VMs with a large start-up and licensing cost. |

## Decision

Keep `sandbox-exec`. No successor is usable today: App Sandbox does not fit the model, and the Endpoint Security descendants client needs macOS 27 and has open questions.

- The isolation is behind one seam: the worker builds a wrapper command (`cantor.sandbox.profile`, `cantor.bwrap.args` in `src/60_worker.u`). Replacing the engine means producing a different wrapper (or a launcher program) there; nothing else depends on SBPL.
- Revisit when macOS 27 is the oldest macOS we support, or if `sandbox-exec` stops working. At that point: try `es_new_descendants_client` in a small signed helper that supervises one Action, and check network denial, the entitlement, and crash behaviour.
- A Linux worker in a container (cantor-kfv) is the isolation that does not depend on this question.
