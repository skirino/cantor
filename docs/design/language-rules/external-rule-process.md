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

## Declaration of the Provider type (undecided)

The name of the field in which the external JSON declares the Provider type, and how type names are expressed, are undecided. See [Provider and dependencies of an external JSON target](../../spec/language-rules/external-rule-process.md#providers-and-dependencies-of-targets-from-external-json).

## Execution of the discovery process (undecided)

The implementation corresponding to [obtaining and execution environment of discovery tools](../../spec/planning/target-discovery.md#obtaining-and-execution-environment-of-discovery-tools) is undecided. The discovery process runs locally on the same machine as the build tool. Decide how to create the local execution environment (such as a container) and how to provide the repository snapshot read-only. When building for Linux x86_64 from a macOS arm64 build tool, a local Linux container is needed.
