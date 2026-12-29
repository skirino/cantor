# Execution requirements and worker capabilities

Corresponding spec: [execution requirements and worker capabilities](../../spec/execution/worker-capabilities.md)
(also [waiting for workers](../../spec/execution/scheduling.md#waiting-for-workers), [demand](../../spec/execution/worker-scaling.md#demand),
[Action Cache identity](../../spec/caching/action-cache-identity.md#items-in-the-key)).

Requirements satisfied: an Action can require instruction-set features beyond its platform; workers advertise what their
environment provides; both brokers dispatch only to a compatible worker; an Action without requirements keeps its key.

Implementation: `packages/cantor-internal/48_capabilities.u`, both brokers and the worker (cantor-pkyp).

## Model: a set of capability tokens

The platform id (`<platform>+<base environment>`) stays as it is and is matched exactly. Beside it, a requirement and a
capability are each a **set of tokens**:

```text
compatible(job, worker) = job.platformId == worker.platformId && job.requires ⊆ worker.capabilities
```

Cumulative levels are expanded before they reach a broker (`x86-64-v3` → `{x86-64-v2, x86-64-v3}`; `x86-64` and
`x86-64-v1` → nothing). A broker therefore only tests set inclusion and knows no architecture, level or feature name,
so a new token needs no broker change.

### Vocabulary

One table in `cantor-internal`, used by the engine to validate and normalise requirements and by the worker to detect
capabilities. Initially only `linux-x86_64` has tokens. Named features are spelled as compilers spell them
(`-m<name>`).

| Token | Detected from the `/proc/cpuinfo` flags |
|---|---|
| `x86-64-v2` | `cx16 lahf_lm popcnt pni sse4_1 sse4_2 ssse3` |
| `x86-64-v3` | v2 and `avx avx2 bmi1 bmi2 f16c fma abm movbe xsave` |
| `x86-64-v4` | v3 and `avx512f avx512bw avx512cd avx512dq avx512vl` |
| `aes`, `pclmul`, `adx`, `rdrnd`, `rdseed`, `gfni`, `vaes`, `vpclmulqdq` | `aes`, `pclmulqdq`, `adx`, `rdrand`, `rdseed`, `gfni`, `vaes`, `vpclmulqdq` |
| `sha` | `sha_ni` |
| `avxvnni`, `avx512vnni`, `avx512vbmi`, `avx512vbmi2`, `avx512bf16`, `avx512fp16` | `avx_vnni`, `avx512_vnni`, `avx512vbmi`, `avx512_vbmi2`, `avx512_bf16`, `avx512_fp16` |

An unknown token is a static error of the target (query validation). A token of another architecture than the Action's
platform (`x86-64-v3` on `linux-arm64`) is an error when the Action is resolved, before anything is submitted: neither
is a wait for a worker that cannot exist. A rule that builds for several platforms adds the requirement according to
the configuration's platform.

`host-shell` and `host-commands` are tokens of every platform and do not stand for hardware: they let the Action run
`/bin/sh`, or any program of the host ([sandbox](../hermeticity/sandbox.md#host-commands)). Every worker offers them
without advertising them, and they are not sent to the broker.

## Declaring requirements

`ActionSpec` has an extension slot, so the public type does not change. The item is
`("requires", List [Text "x86-64-v3", ...])`; `cantor.internal.query.actionExtraProblems` knows this key and keeps rejecting
all others. `requiring` and `dsl.requires` merge into one item. An older build tool rejects the item instead of ignoring it.

```unison
cantor.ActionSpec.requiring : [Text] -> cantor.ActionSpec -> cantor.ActionSpec   -- cantor-api
cantor.dsl.requires        : Text -> cantor.dsl.Cmd -> cantor.dsl.Cmd
```

```unison
sh rootTools "pkg/simd-test > pkg/out.txt" |> needs bin "simd-test" |> requires "x86-64-v3" |> outFile "out.txt"
```

- `cantor.dsl.Cmd` has an extension slot of its own (`extra : [(Text, cantor.Value)]`), added before `cantor-types`
  was first published; `toAction` copies it. `Cmd` is not listed in `api/stable.txt`; its recorded hash changes once.
- A test declares its own requirements on the `Cmd` given to `testedBy`. Nothing is inherited from the Action that built
  the binary: [target ISA is not an execution requirement](../../spec/execution/worker-capabilities.md#target-isa-is-not-an-execution-requirement-by-itself).
- Function Actions already carry the slot through publication (`57_fn.u`).
- External discovery accepts an optional `"requires": [..]` on an action, converted to the same item.

## Action object and key

The engine normalises the item (expanded, sorted, without duplicates) into a new field of `ResolvedAction`.

| Requirements | Action object | Key material |
|---|---|---|
| none | v3 / v4, byte-identical to today | unchanged |
| some | new `cantor-action-object-v5`: the early-output list (possibly empty) and the requirements | version 5, including the requirements |

**Every non-empty requirement enters the key.** Neither the engine nor the broker can tell whether a requirement changes
the meaning of an Action; including it costs at most a miss, leaving it out could reuse an unchecked result as a checked
one. Two consequences: spellings of the same set share a key, and attempts shared within a build by Action key always
have equal requirements, so that sharing needs no change.

## Workers

- A worker advertises **one environment**: its platform id and the tokens detected at startup. A list of environments,
  which the spec permits, is a later protocol change; no worker form needs it now.
- On Linux x86_64 it reads the `flags` of `/proc/cpuinfo` and takes what **every** processor has. These are the flags
  the kernel (of the VM, for a VM) exposes, with operating-system support already taken into account (AVX flags are
  cleared without XSAVE). Elsewhere the set is empty.
- Before running an Action the worker checks `requires ⊆ capabilities` again and returns a job error if not. This guards
  against a faulty broker; it is not a proof about the hardware.
- The startup line prints the capabilities next to the platform id.

## Protocol (version 9)

Both brokers change together. Peers of version 8 are rejected as usual.

| Message | Change |
|---|---|
| `hello-worker` | adds `capabilities : [Text]` |
| `submit` | adds `requires : [Text]` |
| `waiting` | adds `requires`; one report per (platform, requirement set), its worker counts being those of compatible workers |
| `held` | adds `requires` |

`workers <platform id>` (local pool startup) is unchanged.

## Broker

Queues stay **per platform id**, which keeps submission order across requirement sets. A job records its requirement set
and a registered worker its capability set; the Unison broker's `workers` count per platform becomes the sets of the
registered workers.

- **Dispatch**: `dequeue` (`takeFair` in `broker.ts`) first restricts the queue to the jobs this worker is compatible
  with, then applies the existing fairness rule. An older incompatible job does not block a later one. A retry goes back
  with its requirements. No preference among compatible workers.
- **No compatible worker**: "no worker registered for the platform" becomes "no compatible worker". The watchdog is
  armed for each queued job that has none, and again when the last compatible worker drains or is lost.
- **Error text** names what is missing: `no worker is registered for platform linux-x86_64+… that provides x86-64-v4
  (waited 5s; 3 workers of the platform are registered)`, or `no single worker of platform … provides all of …` when
  each token exists somewhere.
- **Pools**: a provisionable platform cannot be assumed to provide any feature. An entry of `CANTOR_BROKER_POOLS`,
  `POOLS` and `broker_pools` may list the capabilities of the pool's workers, separated by spaces
  (`linux-x86_64+sha256:… x86-64-v2 x86-64-v3`). Only a job the entry satisfies waits for the pool.
- **Observations**: each platform entry gains `requirements`, a list of `{requires, queued, running, held,
  unsatisfiable}`, present when the platform has demand with requirements.

The build tool's waiting line shows the set: `[waiting] linux-x86_64+… (x86-64-v3): 1 of 1 compatible workers busy, …`.
`cantor query` shows the requirements of an Action.

## Tests

| What | Where |
|---|---|
| normalisation, unknown and wrong-architecture tokens, duplicate item | unit tests |
| detection from fixed `cpuinfo` texts (also processors with differing flags) | unit tests |
| keys without requirements unchanged; with them, distinct; v5 codec round trip | unit tests |
| matching, skipping an incompatible older job, busy compatible worker waits, error when none is compatible, loss of the last compatible worker, retry, pools | `cantor.tests.brokerCapabilities` and `tools/test/miniflare-broker/test.mjs`, with raw worker frames that announce any capabilities |

Raw frames make the broker tests independent of the host, so they run on macOS. Detection on a real x86_64 host is a
short smoke check.

## Not done

Capabilities of arm64 and macOS, several environments per worker, deriving requirements from a rule's compiler target
options. A worker has not been run on a real x86_64 host: detection was checked with fixed `cpuinfo` texts and with the text of
one such host.

## Decisions

| Choice | Decided | Rejected |
|---|---|---|
| requirements in the key | always | each item says whether it affects the result: more cache sharing, unsafe when wrong |
| feature vocabulary (an open question of the spec) | the fixed table above | advertise every cpuinfo flag as it is: no table to extend, but no validation and Linux spellings |
| wrong-architecture token | an error | treat it like any unmet requirement |
| `Cmd` | extension slot | only `cantor.ActionSpec.requiring`: tests declared by `testedBy` could not require anything without rewriting the spec |
