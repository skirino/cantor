# Spike: an Action output published before Action completion

Issue: cantor-m1z5. Question: can a dependent start on an Action output before the producing Action
exits, using Rust metadata compilation as the example?

## Result

Yes at the scheduling boundary. `scripts/spikes/early_output.sh` is a standalone scheduler/protocol
spike, not a cantor engine integration or a production Rust rule. It starts one logical producer
with one `rustc --crate-type rlib --emit=metadata=liba.rmeta,link=liba.rlib` invocation. A publisher
observes stable metadata, hashes it, copies it to a digest-addressed object, and publishes a ready
marker. The dependent then runs `rustc --emit=metadata` with only that immutable object as
`--extern a=...`; it has no path to `liba.rlib`. The logical producer still waits for the original
rustc process and a deliberately slow late Action phase before reporting Action completion.

Repeated runs passed. In the observed successful runs, the dependent started 51–63 ms before the
producer's rustc process exited and finished 1.98–2.00 s before the logical Action completed. The
scheduling assertions require the dependent to start and finish before Action completion; they do not
depend on winning the rustc timing race. The script also asserts that the final metadata and published
object have the same digest and that both the final `liba.rlib` and dependent metadata exist.

The published filename is `lib<sha256>.rmeta`, not just `<sha256>.rmeta`: rustc rejects an extern
location whose filename does not have a recognized `lib*.rmeta`/`lib*.rlib` form. The digest, not the
source sandbox pathname, selects the object consumed by the dependent.

Run:

```sh
scripts/spikes/early_output.sh
```

It requires `rustc`, `python3`, and `sha256sum`, and exits 77 without running when a required tool is
unavailable. It builds in a temporary directory and cleans up its process tree and files. No Cargo
workspace, network access, toolchain download, or change to the cantor engine is required.

## What this does and does not establish

- A completion marker scoped to one declared output is sufficient at the dependency boundary; a
  single all-outputs `ActionResult` is not necessary for this particular scheduling operation.
- Immutable, digest-named publication lets the dependent read an early object without opening the
  producer's subsequently changing sandbox file.
- The poll-for-a-stable-file loop is only spike machinery. It does not provide a sound generic
  publication protocol: stability over a time interval is not proof that a file is complete, and a
  producer could fall back to whole-Action publication when no early marker arrives. Production
  integration needs explicit worker publication and final reconciliation, as described in
  `docs/design/execution/early-outputs.md`.
- The script does not implement general rustc pipelining, discover rustc invocation graphs, measure
  an end-to-end cantor build speedup, or establish early-output retry/failure behavior. Those require
  engine and language-rule work outside this spike.
