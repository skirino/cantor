# JSON example of an external rule

Corresponding spec: [External rule process and versioned JSON](../../spec/language-rules/external-rule-process.md)

An example that returns one `python.library` target with protocol version 1.

```json
{
  "protocol_version": 1,
  "targets": [
    {
      "label": "//app:lib",
      "kind": "python.library",
      "kind_version": 1,
      "attributes": {
        "sources": ["app/main.py", "app/util.py"],
        "dependencies": ["//core:lib"]
      }
    }
  ]
}
```

The `attributes` of `python.library` version 1 contain `sources`, an array of strings, and `dependencies`, an array of strings of dependency labels. This is a schema as a conceptual example, and does not mean that all kinds have the same attributes.

A kind-specific adapter translates such attributes into the common `ArtifactRef` form; source paths are repository-relative and generated output declarations are package-relative. The common IR does not retain an arbitrary input name.

## First implementation (`packages/cantor-internal/47_json.u`, `packages/cantor-internal/83_discovery.u`)

**Declaring and running.** A package with a `DISCOVER.json` is discovered by an external process (it may also have a `BUILD.u`; the targets are merged, and a duplicate label is an error):

```json
{"command": ["tools/discover.sh", "--flag"], "timeout": 60}
{"command": ["ws/tools/units.py"], "interpreter": {"tool": "python", "path": "python/bin/python3"}}
{"command": [{"tool": "aqua:jqlang/jq"}, "-n", "-c", "..."]}
```

**What may run** (cantor-jdkz). `command[0]` is a path inside the repository or a pin; `interpreter`, when given, is a pin and runs `command[0]`. A pin is `{"tool": <name of a mise.lock entry>, "path": <program in the archive>}`; `path` is required for an archive and refused for a single file. A path outside the repository and a name to look up on `PATH` are errors. Without `interpreter`, a script of the repository may only have `#!/bin/sh`: any other `#!` line would pick a program of the host.

- The entry of the platform of the build tool is used (`url` and a `sha256` checksum in `mise.lock` at the repository root; a missing one is an error). mise is not run.
- The file is fetched by the build tool as a fetch Action would (a child process, ended after 600 s), verified, unpacked with `/usr/bin/tar` if it is an archive, and kept in `<store>/tools/<sha256>/`. That happens only when the discovery runs, also in a query; a cached discovery result needs no tool.
- The tool's directory is readable and not writable in the sandbox.
- The sha256 and the path in the archive (or the content digest of a repository file) of the interpreter and the tool are in the cache key, and `mise.lock` is in the read set.

Limits against the [toolchain rules](../../spec/hermeticity/network-fetch.md#obtaining-toolchains) and the [base environment](../../spec/execution/platform.md#base-environment): the `/bin/sh` of a script's `#!` line and the `/usr/bin/tar` that unpacks a pinned tool are the host's and are not part of the key (an accepted exception, cantor-ccvd.7; `query host` lists such a discovery as `host-shell`, and `forbid` in `cantor.toml` refuses it); `.zip` archives are recognised but only unpack where `tar` reads them (macOS).

The build tool runs the discovery locally:

- working directory: the repository;
- environment: `env -i` with `PATH` set to the `bin/` of the [shell tool bundle](../hermeticity/shell-tools.md), a scratch `HOME`/`TMPDIR`, `CANTOR_PLATFORM`, and `CANTOR_PROTOCOL_VERSION`. The build tool assembles the bundle from the pins of `mise.lock` for its platform into `<store>/tools/shell-tools-<digest of the pins>/`; the pins are part of the cache key and `mise.lock` is in the read set. Where `mise.lock` pins no shell (`github:robxu9/bash-static`) the process has no commands on its `PATH`; a lock that pins the shell and not the rest of the bundle is an error. The sandbox still lets a process name a host program by its absolute path;
- isolation: no network; `sandbox-exec` on macOS (repository read-only, scratch writable) and bubblewrap on Linux, otherwise unsandboxed (as Actions are);
- commands: only the programs of the repository, of the pins and of the bundle can be run, and `/bin/sh` of the host only for such a script. A discovery that needs another program pins it;
- result: standard output is the JSON; a nonzero exit or a timeout is an error that quotes standard error.

macOS's `sh` writes here-documents to `/var/tmp`, which the sandbox forbids, so tools use `printf`.

**The JSON.** `protocol_version` (1), `targets`, and `read_set` are required, and unknown fields are errors at every level.

- Parsing uses `@unison/json` (pinned in `tools/dev.sh`); `packages/cantor-internal/47_json.u` adds the strictness checks: numbers are non-negative integers, and duplicate keys, leading zeros, and characters after the value are errors. One leniency cannot be checked afterwards: a trailing comma in an array is accepted.
- `read_set` is what the process says it read: `files`, `directories` (their listings are recorded), and `missing` paths. The build tool records the digests itself, adds `DISCOVER.json` and the tool or `mise.lock` that chose what ran, and reuses the result only while every read holds.
- A file that the process reads but does not report goes unnoticed (the sandbox keeps it inside the repository, not inside its report). This trust is the price of an external process; Unison rules use the engine-mediated `cantor.Build` handler instead.

**Kind `cantor.command` version 2** is a target that runs a command with canonical Artifact paths.

- `attributes`: `argv`; `outputs` (required; each `{"path": package path, "form": "file"|"tree"}`); and `inputs`, `env`, `dependencies` (labels beyond those of the inputs' targets), `default_outputs`, `network`, `timeout`, `platform`, `requires`.
- An input has exactly one form: `{"source": repository path}`, `{"target": label, "output": package path}`, or `{"subpath": <input>, "path": tree-relative path, "kind": "file"|"tree"}`. `kind` becomes `FileSubpath` or `DirectorySubpath` and is never inferred. There is no `as` field, so no per-Action remapping.
- `platform` is `"target"` (default) or `"host"` (the build-tool host and its base environment, for build-time tools).
- `requires` is a list of [capability](../execution/worker-capabilities.md) names the worker must provide (optional).
- The adapter validates structure, labels (the package must be the discovering one), paths, and duplicate declarations, then builds the `TargetSpec` through `cantor.Target.new`, which derives dependencies as for a Unison rule. The engine diagnoses canonical path collisions.

**Kind `cantor.alias` version 1** has `path` (the package-relative alias path) and `original` (one input object in the same form). It becomes `Target.aliasAs`, with the binding as its only default output and no command or Action Cache entry; the dependency on the original is derived as for a command input.

A version-1 `cantor.command` declaration with `as` is rejected with a migration diagnostic. Discovery caches include the adapter/protocol version, so old cached `TargetSpec`s are not reused. Other kinds belong to other adapters.

**The cache** is `plan-cache/discovery/<key>`: the key is the package, what runs (above), the arguments, the platform, the external JSON protocol version, the cantor-build version, **and the adapter/common-IR format version**. The persisted envelope separately carries that format version and a decoder rejects a mismatch before looking at targets. The entry holds the targets and the reads, and is used while `cantor.internal.build.holds` is true. The line `[discover] ran|cached <package>/DISCOVER.json` is printed per package.

Checked by `cantor.tests.json`, `cantor.tests.discovery` (the adapter's errors) and the e2e case `hello-external-discovery` (a run, a hit, an added file and an edited file that the process read re-running the discovery, an unrelated change not doing so, an unknown protocol version and an unknown kind failing).

Pins are checked by `cantor.tests.discoveryPins` and the e2e cases `hello-pinned-discovery` (a single binary) and `rust-workspace` (a Python from an archive).

**Kinds registered by rule libraries are not planned** (cantor-ipxj): the adapter knows `cantor.command` and `cantor.alias`. An external process can express its targets with these, and a rule that wants to translate JSON in Unison can read it at a [dynamic expansion](../../spec/planning/dynamic-graph.md) point. Registration would need the engine to find and evaluate library functions during discovery, and no use asks for it. Adding it later breaks no existing declaration.

## Declaration of the Provider (cantor-5h5)

Implementation: `packages/cantor-internal/83_discovery.u` (the declaration), `packages/cantor-internal/11_build.u` and `packages/cantor-internal/46_buildrun.u` (the `provider` and `fail` operations and their read), `packages/cantor-internal/85_frontend.u` (the lookup), `packages/cantor-api/47_provider.u` (`cantor.provider.require`, `cantor.provider.target`). Checked by `cantor.tests.discovery` and the e2e case `hello-external-provider`.

- **The declaration.** A target may have `"provider": {"type": "<name>", "version": <n>, "value": <JSON>}` (all three required, no other field; `version` 1 or more; `type` a non-empty name such as `python.library`; `value` any JSON that passes the checks of `47_json.u`: non-negative integers, strings, booleans, null, arrays, objects). It is stored with the discovery result (the discovery cache entry is v2) as `(label, (type, version, value as compact JSON text))`.
- **The type is named, not shipped.** The JSON does not carry a Unison type. The rule library that understands `demo.info` version 1 reads the value with `@unison/json`'s `Decoder`; the type is therefore static in the rule, as the spec requires, and the declaration only says which Provider this is.
- **Reading it.** `cantor.Build` has `provider label type version : Optional Text`.
  - It returns the value as JSON text if the discovery of the label's package declared that Provider; `None` if the target or declaration does not exist; and an error naming both when the declared type or version differs.
  - The handler asks the discovery of the package (cached on its own read set). The read is recorded as `ReadProvider label type version result`, so changing the Provider invalidates the `BUILD.u` instantiation that read it.
  - The rule library function `cantor.provider.require label type version decoder` decodes the value; a missing declaration or a decode failure (with the failing path) is a user error.
- **As a `Target<P>`.** `cantor.provider.target label type version decoder` returns `Target a` with the decoded value as its public information. A rule that uses it takes its label and outputs as it does those of any `Target`. The `TargetSpec` inside only stands in for the discovered one: the discovery is what declares the target, and returning the stand-in from `targets` is an error (a duplicate label, or a target of another package). The names of outputs are not checked here, as with other output references.
- **Cycles.** The discovery process does not depend on BUILD.u, so a BUILD.u that reads a Provider cannot form a cycle through it.
- **Ordering of the report.** A discovery that a BUILD.u triggered by asking for a Provider is reported as `ran` in its own line (the frontend config remembers the packages whose discovery ran in this process).
- **Negative and fractional numbers are not planned** (cantor-ipxj): the checks of `47_json.u` refuse them in the whole document. Such a value can be passed as a string, and accepting numbers later breaks nothing.

## Execution of the discovery process

As [the spec requires](../../spec/planning/target-discovery.md#obtaining-and-execution-environment-of-discovery-tools), the discovery process runs locally on the platform of the build tool and receives the target platform in `CANTOR_PLATFORM`. No execution environment of the target platform is created. The sandbox it runs in is described above.
