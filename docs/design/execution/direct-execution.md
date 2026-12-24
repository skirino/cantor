# Direct execution of self-contained application outputs

Corresponding specs: [outputs intended for direct execution](../../spec/execution/build-results.md#outputs-intended-for-direct-execution),
[commands and the exclusion of a generic `run`](../../spec/execution/commands.md#direct-execution-of-application-outputs),
[Action semantics](../../spec/execution/action-semantics.md),
[ArtifactTree](../../spec/artifacts/artifact-tree.md),
[Target and its common representation](../../spec/model/target.md), and
[generic Actions and Providers](../../spec/model/provider-and-action.md).
The concrete path and materialization rules build on [canonical Artifact paths and pure graph aliases](../artifacts/canonical-paths.md).

Requirements satisfied: an explicit rule/adapter contract identifies an application; its default outputs contain
its entry point and complete build-supplied runtime closure; the entry point remains usable after relocation; and
ordinary build reporting supports local invocation without conflating user processes with Actions. This design also
uses the [external Python environment model](../../spec/artifacts/external-dependencies.md) without making Python a
core concept.

**Status:** implemented. The result-mode changes are in the CLI; the helpers are `src/90_python.u`
(`cantor.python.environment`, `cantor.python.application`, `cantor.directExecution.problem` and `.decoder`), with the
acceptance scenarios in `tools/test/python_app_test.sh`. Neither adds nor plans a generic `run` command. The implementation follow-ups are
[Implementation ownership and deferred boundaries](#implementation-ownership-and-deferred-boundaries).

## Decisions and scope

The initial direct-execution path is deliberately small:

1. A rule or adapter explicitly constructs an application and publishes `DirectExecutionInfo` in its typed Provider.
   Neither an executable bit, an Action's `argv`, a rule kind string, nor the presence of test information creates
   that contract.
2. The application target owns all of its default-output declarations. Its packaging Action incorporates every
   required build-supplied runtime file into those declarations, including files originating in dependency targets.
   Building dependencies does not make their own outputs user-visible.
3. The generated entry point locates a fixed, explicit runtime layout relative to itself. It does not search a source
   tree, Action sandbox, CAS, worker directory, ancestor directories, or a generic runfiles tree.
4. `build` continues to report and materialize default outputs. Local and remote execution have the same retrieved
   result. A digest-only result is useful for identity and transfer decisions but is not locally invocable.
5. The core needs no application field or language-specific behavior for this design. Output-oriented UX and typed
   rule-library contracts are sufficient; a future application-aware core query would require a separate spec and
   common-IR proposal.

Self-contained means complete with respect to the application's declared **compatibility envelope**: the supported
OS, architecture, ABI/libc where applicable, and documented base operating-system facilities. It does not require
static linkage of the kernel, system dynamic loader, or every OS library. User-created files, runtime downloads, and
other data not supplied by the build are outside the build-supplied closure and must be documented separately by the
application. A successful cross-platform build does not assert that its output can execute on the build-tool host.

## Explicit application contract

### Typed rule and adapter information

`DirectExecutionInfo` is ordinary typed public information, conceptually:

```unison
unique type DirectExecutionInfo = DirectExecutionInfo
  { entryPoint    : Text  -- PackagePath; a RegularFile declaration owned by this target
  , runtimeRoots : [Text] -- other PackagePath declarations owned by this target
  }

unique type PythonCompatibility = PythonCompatibility
  { targetPlatform  : Text   -- for example "macos-arm64" or "linux-x86_64"
  , baseEnvironment : Text   -- binary/base-system identity used to build this environment
  , userFacilities  : [Text] -- documented user-OS facilities, initially ["/bin/sh"]
  }

unique type PythonApplicationInfo = PythonApplicationInfo
  { execution     : DirectExecutionInfo
  , runtimeTree   : ArtifactRef
  , compatibility : PythonCompatibility
  }
```

These are rule-library types, not additions to `TargetSpec`. `targetPlatform` uses the existing platform spelling;
`baseEnvironment` records the binary/base-system compatibility identity supplied when building the environment,
while `userFacilities` identifies the non-Artifact facilities required from the user's compatible OS. These fields
are explanatory execution metadata; `build` does not automatically compare them with the user's machine. A
`python.application` helper returns `Target PythonApplicationInfo`; a `python.library`, compiler tool, generator, or
arbitrary executable target need not return it. Code accepting a `Target PythonApplicationInfo` gets a typed
entry-point/layout contract instead of searching the target's outputs.

For a target following this contract:

- `entryPoint` names exactly one package-relative `RegularFile` `OutputDecl` and is included in `defaultOutputs`.
  The producing helper makes its executable bit part of the output content.
- `runtimeRoots` contains every other default output required by the application. Each names a complete file or tree
  declaration owned by that same target, not a dependency's `ArtifactRef` and not a tree `SubpathRef`.
- The helper uses `defaultOutputs = entryPoint : runtimeRoots`, in that order. The entry point is consequently the
  first path reported by ordinary output-oriented UX. Ordering is a presentation convention of this helper, not core
  permission to infer that arbitrary first outputs are executable.
- Every build-supplied interpreter, library, module, resource, configuration file, and generated data file needed by
  the documented application operations is present in the entry point or one of those roots. There is no hidden
  second output group needed to make the application work.
- The declarations obey canonical output non-overlap. In particular, a launcher declared as `hello` and a tree
  declared as `hello.runtime` are siblings; declaring `hello` as a tree and `hello/bin/launcher` as another output
  would be invalid.

An external adapter publishes the equivalent versioned Provider value rather than adding a core flag:

```json
{
  "type": "cantor.direct_execution",
  "version": 1,
  "value": {
    "entry_point": "hello",
    "runtime_outputs": ["hello.runtime"]
  }
}
```

The adapter validates the same invariants while constructing ordinary `OutputDecl` paths and `defaultOutputs`.
Provider erasure then behaves exactly as it does for other external targets. The core can report the resulting
outputs, but does not deserialize this Provider or claim to know which arbitrary command target is an application.
An adapter that cannot establish the complete-output and relocation invariants must not emit this Provider.

### Validation responsibilities

Completeness cannot in general be proved from executable bits or the static graph. It is therefore an obligation of
the rule/adapter, checked at three boundaries:

| Boundary | Required check |
| --- | --- |
| Target construction | Entry point and runtime roots are target-owned, disjoint declarations with the required forms; the exact default-output list is supplied; required dependency/environment Artifacts are inputs to the packaging Action; declared resources have unconfined, non-overlapping destinations in the runtime layout. |
| Packaging Action | Copy the declared runtime closure, create the launcher and isolated bootstrap, apply executable modes, verify the launcher with an explicit executable-mode check, and verify structural promises that the environment Provider makes (for example `env/bin/python3`, `bootstrap/entry.py`, and the selected application entry module exist). An absent required output, failed mode check, or packaging command failure fails the Action. |
| Relocation and failure tests | Execute the materialized result away from every build path and exercise sibling application-module and dependency imports, resources, restored application argv, and incomplete-package diagnostics. Output collection alone proves presence of the declared roots, not semantic completeness. |

Merely marking an existing binary executable is not a shortcut around these checks. A rule that has not done this work
can still produce a useful executable Artifact, but it does not advertise `DirectExecutionInfo`.

## Dependency-provided runtime files and canonical paths

`TargetSpec.defaultOutputs` contains package-relative declarations owned by the requested target. It cannot list an
`OutputRef` belonging to a dependency. Thus, “include a dependency Artifact in the application's default outputs”
means **incorporate its content into a declaration owned by the application target**, normally its runtime
`ArtifactTree`.

For example, a Python environment produced at canonical path `python/env` is an input to the application packaging
Action. The Action copies it to `app/hello.runtime/env` beneath the application's own declared `hello.runtime` tree.
The application request `build //app:hello` therefore retrieves `app/hello` and `app/hello.runtime`; it does not
retrieve `python/env` as a separate user output. The dependency still follows the ordinary Action-input edge and is
built or obtained from cache before packaging.

This is not transitive default-output expansion, a graph alias used as an aggregation mechanism, or runtime CAS
lookup. Aliases retain exactly one binding and do not aggregate a launcher with additional runtime roots. A rule may
use an alias to choose a packaging Action's canonical input path, but the required bytes must still end up in the
application target's default declarations.

The two path domains remain distinct:

| Path | Example | Purpose |
| --- | --- | --- |
| Canonical Action identity | `app/hello`, `app/hello.runtime` | Input roots, output declarations, Action keys, ActionResult selection |
| User materialized destination | `/repo/cantor-out/app/hello/hello`, `/repo/cantor-out/app/hello/hello.runtime/` | User inspection and invocation |
| Launcher-relative internal path | `hello.runtime/env/bin/python3` | Relocation-independent application layout |

The target name appears in the user destination because that is where materialization places a target's outputs; it
is not a second generated-output namespace in the Action sandbox. Materialization preserves regular-file versus tree
form, file executable bits, and tree-internal metadata. No launcher embeds any of the three absolute/canonical build
paths above.

## Concrete Python application and generated launcher

### Rule input and output layout

The Python helper accepts at least an environment `Target PythonEnvironmentInfo`, source/application modules, an
entry module, and explicitly destined resource Artifacts. Resource destinations are paths **inside the new output
tree**, not arbitrary per-Action input remappings. `PythonEnvironmentInfo` carries the interpreter's tree-relative
location and compatibility envelope in addition to its environment ArtifactTree.

For target `//app:hello`, the helper fixes the following output contract:

```text
D = cantor-out/app/hello/                       materialized target-output directory

D/hello                                         executable RegularFile; entryPoint
D/hello.runtime/                                ArtifactTree; the only runtimeRoot
  env/
    bin/python3                                 bundled interpreter, not host PATH lookup
    lib/python3.12/...                          matching standard library
    lib/python3.12/site-packages/...            explicit third-party runtime dependencies
    lib/...                                     included runtime shared libraries as required
  bootstrap/
    entry.py                                    generated isolated startup; private implementation detail
  app/
    main.py                                     selected application entry module
    sibling.py                                  sibling application module imported by main.py
    ...                                         other application modules
  resources/
    ...                                         declared build-supplied runtime data
```

The versioned Python directory names are illustrative content within `hello.runtime`, not extra output roots. The
helper may generate `env` using the existing external-environment pattern, but the application tree is its public
runtime boundary. Python bytecode caches, test-only tools, build compilers, and source-repository metadata are not
silently added.

The corresponding environment provides a relocatable interpreter installation: its executable and native extensions
resolve their libraries relative to their own locations (for example with suitable relative loader/RPATH settings).
The launcher must not patch this with an absolute Action path or host `PYTHONHOME`. An environment Provider that only
works at its original installation prefix cannot be used until it has been made relocatable.

### Launcher behavior

The generated launcher is equivalent to the following concrete shell template. Its fixed sibling name is part of the
helper contract; it contains no source, sandbox, CAS, or repository path.

```sh
#!/bin/sh
set -u

case $0 in
  */*) launcher_dir=${0%/*} ;;
  *)
    printf '%s\n' "$0: invoke the materialized launcher by its explicit path" >&2
    exit 126
    ;;
esac
script_dir=$(CDPATH= cd -- "$launcher_dir" && pwd -P) || {
  printf '%s\n' "$0: cannot determine the application directory" >&2
  exit 126
}
runtime=$script_dir/hello.runtime
python=$runtime/env/bin/python3
bootstrap=$runtime/bootstrap/entry.py
main=$runtime/app/main.py

incomplete () {
  printf '%s\n' "$0: incomplete application output: $1" \
    "Rebuild //app:hello and keep hello with the complete hello.runtime/ tree." >&2
  exit 126
}

[ -d "$runtime" ] || incomplete "missing hello.runtime/"
[ -x "$python" ] || incomplete "missing or non-executable hello.runtime/env/bin/python3"
[ -f "$bootstrap" ] || incomplete "missing hello.runtime/bootstrap/entry.py"
[ -f "$main" ] || incomplete "missing hello.runtime/app/main.py"

# These overrides would defeat the packaged interpreter paths. -I also ignores
# PYTHON* variables, user site-packages, the script directory, and the process cwd
# for initial import lookup; the bootstrap adds only its packaged app directory.
unset PYTHONHOME PYTHONPATH PYTHONSTARTUP PYTHONINSPECT PYTHONUSERBASE PYTHONEXECUTABLE
exec "$python" -I "$bootstrap" "$@"
```

`exec` preserves application argument boundaries and normal exit/signal behavior. The directory change used to find
the launcher occurs in command substitution, so the application inherits the caller's working directory. `/bin/sh` is
an explicit facility of the direct-invocation compatibility envelope. A hermetic test of this shell template must
declare and use the required shell tool bundle; this user-OS facility is not an exception to Action input isolation.
The real materialized launcher path is the invocable entry point; `PATH` lookup for a bare launcher name and adding a
symlink at an unrelated location are not part of the initial layout contract.

The launcher does **not** execute `main.py` directly: Python isolated mode omits even the initial script's directory
from `sys.path`, so direct `python -I app/main.py` execution would break `main.py`'s sibling imports. Instead, the
helper generates this exact bootstrap at `hello.runtime/bootstrap/entry.py`:

```python
import runpy
import sys
from pathlib import Path

RUNTIME_ROOT = Path(__file__).resolve().parent.parent
APP_DIR = RUNTIME_ROOT / "app"
ENTRY_MODULE = APP_DIR / "main.py"

sys.path.insert(0, str(APP_DIR))
sys.argv = [str(ENTRY_MODULE), *sys.argv[1:]]
runpy.run_path(str(ENTRY_MODULE), run_name="__main__")
```

The interpreter opens the bootstrap by its absolute filename, and `runpy.run_path` opens the selected entry module by
its absolute filename; neither operation needs a source-tree or cwd import lookup. The bootstrap itself retains
isolated mode. It derives `APP_DIR` solely from its packaged `__file__`, inserts exactly that fixed application
directory into `sys.path`, and leaves the interpreter's packaged stdlib/site-packages entries intact. Application
sibling imports such as `import sibling` therefore resolve from `hello.runtime/app`, not from the script directory
rule under non-isolated Python, the caller's cwd, `PYTHONPATH`, or a host installation.

At bootstrap startup, `sys.argv` contains the bootstrap filename followed by the caller's arguments. The assignment
before `run_path` restores the interface of the selected entry module: `sys.argv[0]` is its packaged `main.py` path and
`sys.argv[1:]` contains exactly the original user arguments. `runpy.run_path(..., run_name="__main__")` also gives
the entry module its own `__file__`; normal exceptions and `SystemExit` propagate without conversion into build/test
results.

`bootstrap/` is not added to `sys.path`, the runtime root is not exposed as a general import root, and the Provider
exposes no bootstrap symbols. The bootstrap is consequently startup machinery rather than application API; the app
cannot accidentally depend on importing it while resolving sibling modules. Only the selected `app/` directory is a
first-party application import location. Resources continue to be data beneath that application directory's parent,
not Python modules.

Application code uses its own concrete module location for data, for example:

```python
from pathlib import Path

APP_ROOT = Path(__file__).resolve().parent
MESSAGES = APP_ROOT.parent / "resources" / "messages.json"
```

There is no runfiles environment variable, workspace-name mapping, upward search, or dependency-label lookup. If a
required file is absent, the launcher gives a specific incomplete-output diagnostic for its structural checks;
Python/import/resource failures thereafter identify the concrete application-relative missing component. The launcher
never falls back to `/usr/bin/python3`, a `python3` found through `PATH`, another environment elsewhere in the
repository, or the original dependency output.

## Runtime process context versus build and test Actions

Direct invocation is an ordinary user process. Its context has the following ownership:

| Concern | Direct user invocation | Build or hermetic test Action |
| --- | --- | --- |
| argv | Shell forwards caller arguments unchanged to the bootstrap; the application sees its selected packaged entry module as `sys.argv[0]` and exactly the caller arguments as `sys.argv[1:]` | Declared Action `argv` |
| environment | Inherited from the caller, except interpreter-path overrides explicitly neutralized by this launcher | Explicit hermetic Action environment |
| cwd | The caller's current directory; launcher does not change it | Declared Action cwd in its sparse repository |
| credentials/user configuration | Supplied by the user through ordinary files, environment, agents, or OS facilities | Only explicit inputs and the Action's isolated environment; remote-store credentials are not application inputs |
| network | Governed by the user/host, with ordinary non-hermetic side effects | Governed by declared Action network policy and worker isolation |
| caching and cleanup | No Action key, ActionResult, test cache entry, worker timeout, sandbox cleanup, or descendant containment | Existing Action identity, result, cache, timeout, isolation, and containment rules |

Build configuration, `--env` settings, target platform selection, packaging-tool arguments, and packaging Action
network policy are not captured as a second runtime configuration. Only deliberate launcher constants and packaged
files cross that boundary. A test of the application declares its own test Action inputs, `argv`, environment, cwd,
network policy, and timeout. Its cache hit is a test result, not execution of the user's later command and not proof
that arbitrary user configuration or network operations will succeed.

A user supplies application options to the launcher. The shell passes them after the fixed `-I`/bootstrap prefix as
data, not interpreter options, and the bootstrap restores them as the selected entry module's arguments. If an
application deliberately supports a debug/interpreter option, that option belongs in its documented application
interface; it does not replace the packaged interpreter command or turn the whole build configuration into runtime
arguments.

## Output discovery, retrieval, and invocation UX

### Ordinary local, cache-hit, and remote results

The existing target-owned destination remains:

```text
cantor-out/<package>/<target>/<declared output path>
```

Result reporting is extended to include each selected default output's declaration, form, and absolute retrieved
path, preserving declaration order. For the Python target above, successful output is conceptually:

```text
built //app:hello
  file hello -> /repo/cantor-out/app/hello/hello
  tree hello.runtime -> /repo/cantor-out/app/hello/hello.runtime/
```

The rule documentation identifies `hello` as the `entryPoint`; `query show //app:hello` exposes the ordered default
output declarations without running Actions. Generic `build` and `query` do not infer this role and do not label every
executable file as an application. For a target built by this Python helper, invocation is simply:

```sh
/repo/cantor-out/app/hello/hello --name "Alice Smith"
```

This works identically after a cold local build, a local Action Cache hit, and a remote build whose defaults were
retrieved from the CAS. Completion/materialization failures are reported as failures, and no output list is advertised
as a successful complete result until every selected default root for that target has been retrieved. Dependency-only
outputs never appear merely because they were built. Once retrieval succeeds, the build tool and worker sandbox are
no longer involved in invocation.

### Digest-only reporting

The build option is `cantor build --digest-only <target>...` (`test` rejects it). It resolves the same successful final outputs
and content digests but skips default-output materialization and target-owned `action.log` writes. It reports logical
package-relative paths, forms, and immutable digests rather than presenting a nonexistent local path:

```text
built //app:hello (digest only; outputs not materialized)
  file hello sha256:<launcher-digest>
  tree hello.runtime sha256:<tree-digest>
No local invocation is available from this result. Run cantor build //app:hello to retrieve all default outputs.
```

The digest text is Cantor's canonical digest in hexadecimal: the SHA-256 of the content, followed by one byte that marks
an executable file (`01`) or a tree root (`02`). This mode does not fetch individual runtime members and does not execute anything
from a CAS path or worker staging directory.

A digest-only invocation must not delete or update existing output destinations. Its footer therefore also means that
an old file at the ordinary destination may be stale and that its bytes are not certified by the digest-only report.
Users wanting invocation must perform an ordinary retrieving build and use the paths from that successful report.
Compatible-platform checks, runtime argv/environment selection, and application execution remain separate operations
in both modes.

### Relocation

The relocatable unit of the Python helper is the target-output directory `D`, including both declared roots. A user
can copy `D` to another compatible machine or renamed directory while preserving metadata, then invoke the copied
`hello`. `D` and its ancestors may be renamed; the sibling root basenames remain `hello` and `hello.runtime`.
`action.log` and other non-default files under `D` are not required. Alternatively, copying only `hello` and
`hello.runtime/` together works because their relative layout is unchanged.

Copying just the launcher, just selected `site-packages`, or omitting a required resource directory and its files is
not a supported relocation of the complete result. Empty directories are not significant output content: the helper
does not place a runtime requirement on one because ArtifactTree restoration may omit it. The tests below make these
limitations visible rather than allowing a silent fallback to build locations.

## Relocation and failure test matrix

These scenarios are acceptance tests for the rule-library and result-reporting implementations, not tests run for
this documentation-only design task.

| Scenario | Procedure | Required observation |
| --- | --- | --- |
| Cold local retrieval | Build with an empty Action Cache, record the two reported roots, and invoke the reported launcher with arguments and a data read. | Launcher/tree and executable bits exist at exactly the reported paths; no dependency output directory is materialized; exit and output are correct. |
| Cache-hit and remote retrieval | Repeat locally from cache and separately populate a remote CAS, remove user destinations, build remotely, then invoke. | Same declarations, forms, digests, destination layout, and behavior; retrieval needs no original worker/sandbox files. |
| Digest-only with no destination | Remove the target destination and run `--digest-only`. | Both root digests/forms are reported; no destination or target Action log is created; no invocation path is claimed. |
| Digest-only with stale destination | First leave different old bytes at the destination, then run `--digest-only`. | Old files remain untouched; the result explicitly says they were not refreshed and cannot establish the reported digests. Ordinary build subsequently replaces them and enables invocation. |
| Rename and relocate | Copy both roots into a renamed path containing spaces, invoke from an unrelated cwd, and read a packaged resource. | Imports/resource reads work; argv containing spaces stays one argument; observed cwd is the caller's; no build path appears in diagnostics. |
| Sibling application-module import after relocation | Have `app/main.py` import a fixture-only value from sibling `app/sibling.py`, copy the complete output to a renamed/space-containing path, make the original repository, `cantor-out`, CAS, and Action sandboxes inaccessible, and invoke from an unrelated cwd with a misleading host `PYTHONPATH`. | `main.py` prints the unique value from its packaged `app/sibling.py`; appending `sys.path`/`sys.argv[0]` to the fixture report shows only the fixed relocated `app/` first-party import root and selected `app/main.py` argv zero. There is no bootstrap-directory, cwd, host-module, build-path, or runfiles fallback. The same scenario fails if the bootstrap merely relies on `python -I main.py`. |
| Independence from build locations | After copying, make the repository, original `cantor-out`, CAS, worker sandboxes, and build-tool environment variables inaccessible and run the copy with a minimal ordinary `PATH`/`HOME`. | Result is unchanged; no runfiles/source/CAS/sandbox lookup occurs and no host Python is used. |
| Runtime environment boundary | Build with sentinel `--env BUILD_ONLY=...`, invoke with `APP_ONLY=...`, and have the fixture print both plus its cwd and argv. | `BUILD_ONLY` is absent unless independently present in the caller environment, `APP_ONLY` is visible, cwd/argv are the user's, and ambient Python path overrides cannot redirect imports. |
| Non-hermetic user behavior | Supply runtime configuration/credentials through a temporary user location and use an explicitly test-approved local loopback service. | User-selected settings work as ordinary process behavior; no Action result/cache entry for that invocation is created. |
| Runtime tree omitted | Move `hello.runtime` away and invoke the retained launcher. | Stderr names the missing sibling tree and complete-output repair step; exit is 126; there is no host-PATH or ancestor search. |
| Interpreter omitted or not executable | Remove `env/bin/python3` or its executable bit while retaining other files. | Stderr identifies that exact component, exit is 126, and even a working host `python3` is not attempted. |
| Bootstrap omitted | Remove `bootstrap/entry.py` while retaining the application files. | Stderr identifies that exact generated startup component and exit is 126; the launcher never retries direct `-I main.py` execution. |
| Application entry omitted | Remove `app/main.py`. | Stderr identifies that exact component and exit is 126 rather than starting an interactive/host interpreter. |
| Sibling application module omitted | Retain `app/main.py` but remove its imported `app/sibling.py`, even when the cwd or host `PYTHONPATH` contains another module of that name. | `ModuleNotFoundError` identifies the missing application import; no cwd/host/build-tree substitute is imported and no success is reported. |
| Dependency or resource omitted | Deliberately make the helper omit an imported third-party package or a declared resource in separate fixtures. | Relocation tests fail deterministically at the affected operation, including with original dependency outputs inaccessible; the fixture is rejected as an example of incomplete packaging. |
| Truncated runtime installation | Remove required stdlib/native-library members beyond the launcher's structural preflight. | Failure is nonzero and names the loader/import/component involved; there is no silent use of host stdlib/site-packages. |
| Incompatible user platform | Inspect an output built outside the user's declared compatibility envelope without requiring the build to fail. | Build/result identity remains valid; direct local usability is not claimed. If attempted, OS loader/exec-format failure is reported normally by the host. |
| Entry-point mode regression | Remove the launcher's executable output mode during a deliberately broken packaging test. | The packaging Action's explicit executable-mode check fails and no successful application result is produced; a compliant build always emits an executable launcher. |
| Hermetic test versus user invocation | Run the app through a declared test Action with fixed test inputs, then as a copied user process with different context and repeated inputs. | Test has ordinary Action cache behavior; user runs are not test runs or cache entries and retain their own argv/env/cwd/network results. |

## Implementation ownership and deferred boundaries

The design is split into ordinary output/result work and ordinary rule-library work:

- **cantor-r92e — output reporting and digest-only retrieval.** Implement the report forms, digest-only behavior,
  executable/tree materialization checks, and local/cache/remote UX tests. This changes CLI/result/materialization
  handling only; it reuses current `TargetSpec.defaultOutputs`, `OutputDecl.form`, resolved `Digest`s, and canonical
  destination mapping.
- **cantor-d0lq — Python direct-execution helpers.** Implement `DirectExecutionInfo`/`PythonApplicationInfo`, the
  environment/resource packaging helper, relocatable launcher and isolated generated bootstrap, adapter Provider
  validation as needed, and the matrix above. These are typed rule/adapter functions producing existing target and
  Action values.

Both issues depend on `cantor-a6e4`; neither is implemented by this design change. No issue for a generic `run`
command is created or implied.

No additional core `Target`, `TargetSpec`, `ActionSpec`, common Provider-erasure, Action key, or scheduling field is
required. If future UX requires enumerating *only applications* before evaluating their rule-specific Providers, that
would be a new standard-public-information proposal with its own spec approval, compatibility/versioning design, and
core implementation issue. It is not necessary for the output-oriented invocation UX settled here.

Single-archive export/install tooling, automatic relocation when invoking an unrelated symlink to the launcher, and
automatic detection that a remote output matches the local user's runtime platform are also outside this initial
contract. They do not block building, retrieving, discovering, relocating, and directly invoking the explicit layout
above. Existing concurrent-configuration behavior of the mutable `cantor-out` destination remains governed by the
[local-store design](../storage/local-store.md#concurrent-builds-in-one-repository-cantor-u1s), not by application
runtime logic.
