# Spike: discovery and the engine with thousands of targets

Issue: cantor-3oin (a gap found by the Rust spike, [rust-per-invocation-actions.md](rust-per-invocation-actions.md)). Script: `scripts/bench_many_targets.sh [N ...]` (`BENCH_JOBS`, default 8).

Setup: one discovery process returns N trivial `cantor.command` targets as N/10 chains of 10 (each reads the previous output), plus one target that depends on the chain ends (564 KB of JSON for N=2000; the tool itself takes 2 s in Python). Measured on a development laptop (macOS arm64), local pool, an empty store; peak memory is the resident set of the `cantor` process.

| N | cold build, `-j 8` | build again, all cached | peak memory (cold / cached) |
| --- | --- | --- | --- |
| 200 | 5.5 s | 1.6 s | 224 / 226 MB |
| 1000 | 19.4 s | 5.3 s | 291 / 287 MB |
| 2000 | 40.3 s | 10.3 s | 352 / 299 MB |

## Findings

- **No limit in the protocol or the engine at this size.** Discovery (parsing and validating the JSON), the plan, and the execution of 2000 targets work; the time grows linearly (20 ms per target cold with 8 workers, including a sandboxed process per Action; 5 ms per target when everything is cached).
- **Memory** grows by about 100 MB per 1000 targets above a base of about 220 MB (the frontend's JSON values and the plan are kept for the whole build). Not a problem at thousands; at tens of thousands it would be.
- **The default is one worker.** `cantor build` without `-j` runs one Action at a time (`-j 1`): the same 1000 targets take 88 s instead of 19 s. The default has since become the number of CPUs (at most 8) (cantor-1qrw).
- **Progress output.** Status lines are printed in dependency order at the end of the build; during a long build only the `[waiting]` reports appear (every few seconds). With thousands of targets a live counter would be more useful than per-target lines.
- **The cached rebuild** (5 ms per target) is dominated by the per-target cache lookups, not by discovery (which is cached). It is the cost of a no-op build of a large workspace: 10 s for 2000 targets is acceptable, but it is where a daemon or an in-memory index would help first.

A real workspace (the 200-600 units of a Rust workspace with registry crates) is inside this range; no core change is needed for it.

## One target out of many packages

`scripts/bench_one_of_many.sh`: N independent packages (one `BUILD.u` and one target each), an empty store, `-j 4`.

| N | build one target | build all N targets |
| --- | --- | --- |
| 10 | 4.9 s | 7.6 s |
| 60 | 2.5 s | 37.7 s |

Building one target takes the same time whatever the size of the repository (the 4.9 s at N=10 is the first UCM start of the run): only the `BUILD.u` of the packages in the closure of the requested label is compiled. The cost of the whole repository appears only when all of it is requested.
