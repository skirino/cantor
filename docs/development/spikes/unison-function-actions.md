# Spike: Unison functions as Actions (cantor-olk)

Question: can a pure typed Unison function, published by content address, run on a worker as an Action and be cached like any Action? Prototype: `src/57_fn.u` (publish, the Action form, the runner), the branch of `cantor.worker.executeCancellable` that runs the marker `cantor:fn`, `cantor-worker --run-fn` (one function on one file, in a process that lacks the function's code), `test/unit/61_fn_tests.u`, `scripts/spikes/fn_action.{u,sh}`.

## What the prototype does

- The Action is data: `ActionSpec ["cantor:fn", <hex digest of the published function>] [("in", input)] ["out"]`. The function has the type `Text -> [Text]`: the content of `in` goes in, the lines go to `out`.
- `cantor.fn.publish store f` = `cantor.uo.publish`: the envelope of the function value and, per definition, its code closure go to `unison-objects/`. The worker loads the function with `cantor.uo.load` (the code that its process lacks is fetched from the store and installed with `Code.cache_`), applies it and writes the output file. No command, no sandbox process: the function runs in the worker.
- Three functions that exist only in a scratch codebase were published and run by `cantor-worker --run-fn`, a separate process whose bundle lacks them: an upper-casing one, a word count that uses `Map`, and a key lister that uses `@unison/json`. All three gave the right output.

## Measurements (macOS arm64)

| function | closure in `unison-objects/` | run in a fresh worker process |
| --- | --- | --- |
| upper (Text, List) | 24 objects, 1.7 KB | 0.93 s (cold file cache) |
| words (Map) | 64 objects, 8.8 KB | 0.26 s |
| keys (@unison/json) | 99 objects, 17.3 KB | 0.29 s |

The start of the bundle alone is 0.24-0.27 s (`cantor-worker` without arguments), so loading about 100 definitions and applying the function costs **tens of milliseconds**: in a worker that is already running, a function Action has almost no overhead of its own (a trivial `tr` process is ~0.01 s, and a function Action needs no process start). A closure is one object per definition: 24 to 99 objects for tiny functions, which against a remote store is as many requests (the pack idea of cantor-cuc2 applies: ship the closure as one object).

## Answers to the questions of the issue

1. **The Action form and key.** Marker + digest of the function's envelope + the input digests; the Action key follows (tested: same function and input -> same key, another function or input -> another key). Needed in addition: the runtime/serialisation version (a function loaded by another runtime is another computation): cantor-hpvk.
2. **Abilities.** The entry point has the type `Text -> [Text]` (no IO): that is the restriction by construction. But `cantor.uo.load` checks only a tag, `Value.load` does not check types and `Code.cache_` installs what the store holds: the restriction holds when whoever writes `unison-objects/` is trusted (cantor-06y authorises writes), not against a hostile writer. For untrusted code a process boundary and the sandbox are still the guarantee: cantor-m1sx.
3. **How the code reaches the worker.** Works (above), with the closure sizes measured; per-definition objects are many small objects: one pack per closure would be better (cantor-hpvk).
4. **Isolation.** In-process there is no timeout, memory limit or cancellation for the function and a crash takes the worker down (a process Action is killed by the worker). Recommendation: a child process (the ~0.25 s start is the price) for anything but trusted build code: cantor-m1sx.
5. **Determinism.** A pure function of its inputs: no clock, randomness or files unless an ability gives it (none is given). `Map.toList` is ordered. The result is cached under the Action key like a process Action's.
6. **Composition.** The output is an ordinary Artifact; it can be the anchor of a dynamic expansion or be read by discovery. Not wired to `BUILD.u` yet: BUILD.u is pure, so the build tool must publish the closure: cantor-bey6.
7. **Versioning.** Serialisation version 4 (`Value.serialize_v4`, `Code.serialize 4`) and the UCM version belong in the key or in the platform id; not done: cantor-hpvk.
8. **Cost.** Tens of milliseconds for load + apply in a running worker; ~0.25 s when a process has to be started.

## Outcome after the prototype

The build now publishes selected Function Actions and runs them in the isolated loader/runner children described by the Action spec; it no longer applies them inside the worker. `cantor-hpvk` adds a v2 pack containing the value and its full code closure under one whole-object content digest. The pure plan retains a separate declaration ID because closure collection requires IO. Cold remote loading and Action-local staging each transfer/store one object, with canonical entries, inner digest checks, strict framing, and legacy v1 read coverage. The byte-file map ABI, value failures, and runtime/codec identity decided by `cantor-hpvk` are implemented separately by `cantor-mvu1`.

## Recommendation

**Go, in a limited form**, later: worth it for build-time computations written in Unison (generators, manifests, lockfile resolution, targets computed from JSON) where today an external process or a dynamic expansion is needed, with trusted code (the repository's own) in the worker and a child process for anything else. It needs four things before it is a feature: the build tool publishes closures (BUILD.u is pure: cantor-bey6), limits and isolation (cantor-m1sx), typed multi-file inputs and outputs with the runtime version in the key and the spec text (cantor-hpvk), and the closure as one object (cantor-hpvk). The prototype stays in the tree (marker `cantor:fn`, small and inert without it).
