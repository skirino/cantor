# Spike: startup of a client-only bundle for the resident engine

Issue: cantor-71l5. Measured on 2026-12-28, macOS arm64 (8 cores), self-built UCM, **while the machine was loaded** (load average 25 to 38), with `tools/spikes/client_bundle.sh` (30 to 40 runs each). The minimum is closer to an idle machine than the median.

The client bundle (`tools/spikes/client_bundle.u`) has what a client needs: find the repository, compute the engine key, connect, authenticate, send the arguments, relay the output and the exit status. The exchange is a real `query targets` through `cantor engine serve`.

| Program | File | min | median |
| --- | --- | --- | --- |
| prints one line | 46.96 MB | 0.02 s | 0.03 to 0.04 s |
| client code loaded, does not connect | 47.36 MB (+0.4 MB) | 0.02 to 0.04 s | 0.04 s |
| computes the engine key only | | 0.19 s | 0.39 s |
| `shasum -a 256` of `cantor-bin` alone | 59.7 MB | 0.17 s | 0.27 s |
| **client bundle, `query targets`** | 47.34 MB | **0.21 to 0.37 s** | 0.42 to 0.67 s |
| `cantor-bin version` | 59.7 MB | 0.35 to 0.53 s | 0.58 to 0.97 s |
| `cantor query targets --resident` (today's route) | | 0.77 to 0.92 s | 1.5 to 1.8 s |

## Findings

- **Loading a small client costs about as little as loading anything**: the runtime is most of the file, and the client's own code is 0.4 MB, against 12.7 MB of `cantor-bin`.
- **Almost all of the client's time is the engine key**, which hashes the whole of `cantor-bin` (`CANTOR_BIN`) and starts a few processes. The exchange with a running engine adds little.

## Recommendation

Keep the client in Unison; another language is not needed for startup.

1. Give the client an entry point of its own (with `cantor-engine`, cantor-043j), so that a resident command does not load `cantor-bin`.
2. Do not hash the engine executable on every command: let the build of an installation write its digest next to it (the files of a release are already verified by the closure record), or hash only the small client.

With both, a resident command should start in well under 0.1 s plus the session; that figure is an inference from the rows above, not a measurement. Not measured: Linux, an idle machine, `build`.
