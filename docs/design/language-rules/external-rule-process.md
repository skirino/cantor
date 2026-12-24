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

## First implementation (`src/47_json.u`, `src/83_discovery.u`)

**Declaring and running.** A package with a `DISCOVER.json` is discovered by an external process (it may also have a `BUILD.u`; the targets are merged, and a duplicate label is an error):

```json
{"command": ["tools/discover.sh", "--flag"], "timeout": 60}
```

The tool is a path, inside the repository or absolute. The build tool runs it locally, with the repository as the working directory, `env -i` with `PATH=/usr/bin:/bin`, a scratch `HOME`/`TMPDIR`, `CANTOR_PLATFORM` and `CANTOR_PROTOCOL_VERSION`, and no network. On macOS it runs under `sandbox-exec` (the repository readable and not writable, the scratch directory writable), on Linux under bubblewrap, otherwise unsandboxed (as Actions are). The standard output is the JSON; a nonzero exit or a timeout is an error with the standard error quoted. macOS's `sh` writes here-documents to `/var/tmp`, which the sandbox does not allow: tools use `printf`.

**The JSON.** `protocol_version` (1), `targets` and `read_set` are required; unknown fields are errors at every level. The text is parsed by `@unison/json` (pinned in `tools/dev.sh`) and `src/47_json.u` checks the strictness of the protocol on the library's own `Json` value (there is no type of ours any more, cantor-d6kc): numbers are non-negative integers (the rest is rejected), duplicate keys, leading zeros and characters after the value are errors. The library is more lenient in one place that cannot be checked afterwards: a trailing comma in an array is accepted. `read_set` is what the process says it read: `files`, `directories` (their listings are recorded) and `missing` (paths that did not exist). The build tool records the digests itself, adds the tool and `DISCOVER.json`, and so the result is reused only while every read holds. A process that does not report a file it read is not detected (the sandbox keeps it inside the repository, not inside its report): this is trust in the tool, the price of an external process; the engine-mediated alternative is the `cantor.Build` handler that Unison rules use.

**The migrated kind `cantor.command` version 2** is a target that runs a command with canonical Artifact paths. `attributes`: `argv`, package-relative `outputs` (required, each `{"path": package path, "form": "file"|"tree"}`); `inputs`, `env`, `dependencies` (labels besides those of the inputs' targets), package-relative `default_outputs`, `network`, `timeout`, `platform`. An input has exactly one artifact form: `{"source": repository path}`, `{"target": label, "output": package path}`, or `{"subpath": <another input object>, "path": tree-relative path, "kind": "file"|"tree"}`. `kind` becomes `FileSubpath` or `DirectorySubpath`; omission or digest-based inference is invalid. There is no `as` field and therefore no per-Action remapping. The optional `platform` is `"target"` (the configuration default) or `"host"` (the build-tool host and its base environment, for build-time tools). The adapter validates the structure, labels (the package must be the discovering one), lexical paths, and declaration duplicates, then builds the `TargetSpec` through `cantor.Target.new` so dependencies are derived as for a Unison rule. Engine validation qualifies and diagnoses canonical collisions.

**The kind `cantor.alias` version 1** has `path` (the declaring target's package-relative alias path) and `original` (one input object in the same form). It becomes `Target.aliasAs`/`AliasProduction`, has its binding as its sole default output, and introduces no command or Action Cache entry. The original producer dependency is derived exactly as for a command input. A version-1 `cantor.command` declaration containing `as` is rejected with a migration diagnostic rather than executed with legacy remapping or reinterpreted as version 2. Discovery caches include the adapter/protocol version, so cached legacy `TargetSpec`s cannot cross the boundary. Other kinds remain rules of other adapters.

**The cache** is `plan-cache/discovery/<key>`: the key is the package, the tool's content digest, the command, the platform, the external JSON protocol version, **and the adapter/common-IR format version**. The persisted envelope separately carries that format version and a decoder rejects a mismatch before looking at targets. The entry holds the targets and the reads, and is used while `cantor.internal.build.holds` is true. The line `[discover] ran|cached <package>/DISCOVER.json` is printed per package.

Checked by `cantor.tests.json`, `cantor.tests.discovery` (the adapter's errors) and the e2e case `hello-external-discovery` (a run, a hit, an added file and an edited file that the process read re-running the discovery, an unrelated change not doing so, an unknown protocol version and an unknown kind failing).

Not done: further kinds from rule libraries (the Provider declaration is below), tools that are fetched and pinned (cantor-94x: until then a tool's interpreter, e.g. the one a `#!/usr/bin/env python3` finds, is the host's and is not part of the key), a container for a target platform different from the host's, and kinds other than `cantor.command`.

## Declaration of the Provider (cantor-5h5)

Implementation: `src/83_discovery.u` (the declaration), `src/11_build.u` and `src/46_buildrun.u` (the `provider` and `fail` operations and their read), `src/85_frontend.u` (the lookup), `src/47_json.u` (`cantor.provider.require`). Checked by `cantor.tests.discovery` and the e2e case `hello-external-provider`.

- **The declaration.** A target may have `"provider": {"type": "<name>", "version": <n>, "value": <JSON>}` (all three required, no other field; `version` 1 or more; `type` a non-empty name such as `python.library`; `value` any JSON that passes the checks of `47_json.u`: non-negative integers, strings, booleans, null, arrays, objects). It is stored with the discovery result (the discovery cache entry is v2) as `(label, (type, version, value as compact JSON text))`.
- **The type is named, not shipped.** The JSON does not carry a Unison type. The rule library that understands `demo.info` version 1 reads the value with `@unison/json`'s `Decoder`; the type is therefore static in the rule, as the spec requires, and the declaration only says which Provider this is.
- **Reading it.** `cantor.Build` has `provider label type version : Optional Text`: the value as JSON text if the discovery of the label's package declared a Provider of that type and version for that label; `None` if the target or the declaration does not exist; an error naming both when the declared type or version is another (a mistyped Provider). The handler asks the discovery of the package (cached on its own read set), and the read goes into the read set as `ReadProvider label type version result`, so an edit that changes the Provider invalidates the instantiation of the BUILD.u that read it, and an unrelated change does not. `cantor.provider.require label type version decoder` (a rule library function) uses it and decodes: a missing declaration and a value that does not decode (with the path of the failure) are user errors through `cantor.Build.fail`.
- **Cycles.** The discovery process does not depend on BUILD.u, so a BUILD.u that reads a Provider cannot form a cycle through it.
- **Ordering of the report.** A discovery that a BUILD.u triggered by asking for a Provider is reported as `ran` in its own line (the frontend config remembers the packages whose discovery ran in this process).
- **Not done.** Registering further kinds from rule libraries (the adapter knows only `cantor.command`); Provider values with negative or fractional numbers (the checks of `47_json.u` refuse them); a typed `Target<P>` value for an external target (a rule builds its own typed view from the decoded value); a container for a target platform other than the host's.

## Execution of the discovery process (undecided)

The implementation corresponding to [obtaining and execution environment of discovery tools](../../spec/planning/target-discovery.md#obtaining-and-execution-environment-of-discovery-tools) is undecided. The discovery process runs locally on the same machine as the build tool. Decide how to create the local execution environment (such as a container) and how to provide the repository snapshot read-only. When building for Linux x86_64 from a macOS arm64 build tool, a local Linux container is needed.
