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

Not yet sorted out: whether `sources` is a string of a file path or an Artifact reference.

## First implementation (`src/47_json.u`, `src/83_discovery.u`)

**Declaring and running.** A package with a `DISCOVER.json` is discovered by an external process (it may also have a `BUILD.u`; the targets are merged, and a duplicate label is an error):

```json
{"command": ["tools/discover.sh", "--flag"], "timeout": 60}
```

The tool is a path, inside the repository or absolute. The build tool runs it locally, with the repository as the working directory, `env -i` with `PATH=/usr/bin:/bin`, a scratch `HOME`/`TMPDIR`, `CANTOR_PLATFORM` and `CANTOR_PROTOCOL_VERSION`, and no network. On macOS it runs under `sandbox-exec` (the repository readable and not writable, the scratch directory writable), on Linux under bubblewrap, otherwise unsandboxed (as Actions are). The standard output is the JSON; a nonzero exit or a timeout is an error with the standard error quoted. macOS's `sh` writes here-documents to `/var/tmp`, which the sandbox does not allow: tools use `printf`.

**The JSON.** `protocol_version` (1), `targets` and `read_set` are required; unknown fields are errors at every level. The text is parsed by `@unison/json` (pinned in `scripts/dev.sh`) and `src/47_json.u` converts it to a small type and adds the strictness of the protocol: numbers are non-negative integers (the rest is rejected), duplicate keys, leading zeros and characters after the value are errors. The library is more lenient in one place that cannot be checked afterwards: a trailing comma in an array is accepted. `read_set` is what the process says it read: `files`, `directories` (their listings are recorded) and `missing` (paths that did not exist). The build tool records the digests itself, adds the tool and `DISCOVER.json`, and so the result is reused only while every read holds. A process that does not report a file it read is not detected (the sandbox keeps it inside the repository, not inside its report): this is trust in the tool, the price of an external process; the engine-mediated alternative is the `cantor.Build` handler that Unison rules use.

**The kind `cantor.command` version 1** is the one kind the adapter knows: a target that runs a command. `attributes`: `argv`, `outputs` (required); `inputs` (`{"as": path, "source": repo path}` or `{"as": path, "target": label, "output": path}`), `env`, `dependencies` (labels besides those of the inputs' targets), `default_outputs`, `network`, `timeout`. The adapter validates the structure, the labels (the package must be the discovering one), the paths (inside the sandbox / the repository), the duplicates, and builds the `TargetSpec` through `cantor.Target.new`, so the dependencies of the inputs are derived as for a Unison rule. Other kinds are rules of other adapters, which do not exist yet.

**The cache** is `plan-cache/discovery/<key>`: the key is the package, the tool's content digest, the command, the platform and the protocol version; the entry holds the targets and the reads, and is used while `cantor.build.holds` is true. The line `[discover] ran|cached <package>/DISCOVER.json` is printed per package.

Checked by `cantor.tests.json`, `cantor.tests.discovery` (the adapter's errors) and the e2e case `hello-external-discovery` (a run, a hit, an added file and an edited file that the process read re-running the discovery, an unrelated change not doing so, an unknown protocol version and an unknown kind failing).

Not done: the declaration of the Provider type in the JSON (below), tools that are fetched and pinned (cantor-94x: until then a tool's interpreter, e.g. the one a `#!/usr/bin/env python3` finds, is the host's and is not part of the key), a container for a target platform different from the host's, and kinds other than `cantor.command`.

## Declaration of the Provider type (undecided)

The name of the field in which the external JSON declares the Provider type, and how type names are expressed, are undecided. See [Provider and dependencies of an external JSON target](../../spec/language-rules/external-rule-process.md#providers-and-dependencies-of-targets-from-external-json).

## Execution of the discovery process (undecided)

The implementation corresponding to [obtaining and execution environment of discovery tools](../../spec/planning/target-discovery.md#obtaining-and-execution-environment-of-discovery-tools) is undecided. The discovery process runs locally on the same machine as the build tool. Decide how to create the local execution environment (such as a container) and how to provide the repository snapshot read-only. When building for Linux x86_64 from a macOS arm64 build tool, a local Linux container is needed.
