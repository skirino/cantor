# Spike: overlap package loading and Action execution

Issue: cantor-it2. UCM release/2.0.2, macOS arm64 (8 cores), 2026-12-22. Measured with `scripts/bench_graph_pipelining.sh 30 3`, plus one initial run of the same command with one trial. The default `CANTOR_COMPILE_JOBS=4` was used. No CI jobs or other builds ran during these measurements.

## Question

Does starting an Action as soon as its own frozen transitive closure is loaded save enough on a cold build to justify replacing the current load-then-build scheduler? The repository for the measurement has 30 independent packages of three dependent short Actions each (90 Actions: copy, uppercase, concatenate), using the same package generator shape as the cold-start spike.

## Measurements

Wall-clock seconds; each row is an independently created repository and store.

| Trial | cold query, empty store | cold build, empty store | warm build with `--cache=off` | warm cached build |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 19.01 | 23.10 | 3.50 | 2.33 |
| 2 | 20.02 | 22.68 | 3.42 | 2.31 |
| 3 | 19.94 | 22.83 | 3.37 | 2.22 |
| 4 | 20.47 | 24.12 | 3.43 | 2.25 |
| **Median** | **19.98** | **22.97** | **3.43** | **2.28** |

The cold query performs the same compilation/loading work as the cold build but executes no Actions. Its store is deleted before the cold build, so the query cannot warm that build. The warm `--cache=off` build reuses the plan cache but executes all 90 Actions again and materializes their outputs; the warm cached build separates ordinary loading/materialization overhead from Action execution.

For the medians:

- Cold building adds **2.99 seconds** over cold querying.
- Executing the Actions adds only **1.15 seconds** over the warm cached build.
- An optimistic lower bound for perfect overlap is `max(cold query, warm --cache=off) = 19.98 s`. Compared with the 22.97-second cold build, this is a **13.0%** reduction. The four individual estimates are 11.7–17.7%.

This bound gives the proposal the benefit of complete overlap and ignores scheduling, buffering, and additional frontend overhead. It is an estimate from separate runs, not a prototype result.

## Decision

**Do not implement graph-load/Action pipelining now.** On the requested cold 30-package build, compilation/loading dominates, short Actions add little, and even the optimistic saving is modest. Warm and incremental builds do not have the large cold compilation interval to hide.

The measured upside also understates the implementation cost. `cantor.frontend.precompile` currently finishes its bounded compile waves before the sequential package loader returns any targets. Real overlap therefore requires more than moving `cantor.engine.build`: compile completion, package loading, graph freezing, and engine task creation must be made incremental together. The implementation would also have to preserve:

1. deterministic dependency-order progress despite packages arriving in completion order;
2. collection and reporting of frontend errors before deciding the final build exit;
3. cycle and undefined-label validation across packages that have not arrived yet;
4. fail-fast/keep-going semantics and no Action starts after a relevant frontend failure.

Those changes are not justified by the measured profile. The existing whole-closure implementation already satisfies the graph-freezing contract, so no execution-semantics or E2E change is needed.

## When to revisit

Re-profile before reconsidering this design. Pipelining may become attractive if representative repositories have cold package-loading time comparable to or smaller than their uncached Action execution time, especially with many independent and expensive leaf Actions. A future prototype should record when each package becomes frozen and when the first and last Actions start, and should demonstrate the saving under that profile rather than relying on the optimistic bound above.
