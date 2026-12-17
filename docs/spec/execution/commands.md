# Commands for users

## Purpose and scope

Defines the initial scope of the commands that cantor-build provides to users. The concrete names and options are decided in the [design](../../design/README.md).

## Initial commands

Initially, the commands are limited to the following three.

- **`build`**: Builds the default outputs of the specified targets. How results are returned follows [Build outputs and result reporting for build / test](build-results.md).
- **`test`**: Runs the tests of the specified targets after building the necessary outputs. Result reporting follows the same spec.
- **`query`**: Obtains information about the graph. It is a [read-only query](../planning/graph-validation.md) and does not run build Actions.

## Out of scope

The following are not included in the initial commands. They are added when they become necessary.

- `run` (runs a built executable file)
- `clean` (deletes local outputs and caches)
- Prefetching of toolchains and the like

Other specs may assume the three commands above. Do not newly add descriptions that assume out-of-scope commands.
