# Sharing typed definitions between packages (EXPORTS.u)

Corresponding specs: [Generic Action and Provider](../../spec/model/provider-and-action.md), [typed rules](../../spec/language-rules/typed-unison-rules.md). Implementation: `src/85_frontend.u` (`cantor.internal.frontend.segments`, `assemble`, `sourceOf`), tests `cantor.tests.exports` and the e2e case `hello-exports`.

A `BUILD.u` is compiled on its own, so a rule in package B cannot call a rule on a `Target P` that package A built unless A's definitions are part of what is compiled. A package therefore exposes them in an **`EXPORTS.u`**.

```text
lib/EXPORTS.u    pkg.lib.GreeterInfo, pkg.lib.greeter : Text -> Target GreeterInfo, ...
lib/BUILD.u      targets _ = [Target.erase (pkg.lib.greeter "hello")]
app/BUILD.u      -- cantor-import: //lib
                 shout : Target pkg.lib.GreeterInfo -> Target Nat      -- a rule of app on a Target of lib
                 targets _ = [Target.erase (shout (pkg.lib.greeter "hello"))]
```

## Rules

- **Names**: every name that an EXPORTS.u defines (types, terms, abilities at the top level) starts with `pkg.<package path with dots>.` (`pkg.lib.`, `pkg.core.util.` for `//core/util`, `pkg.root.` for the root package). This keeps the names of different packages apart without renaming anything; the frontend checks it and refuses an EXPORTS.u with a name outside its namespace. The path segments of an exporting package must be Unison identifiers. The constructor of a type is below the type: `pkg.lib.GreeterInfo.GreeterInfo`.
- **Import**: a line `-- cantor-import: //package` in a BUILD.u or in another EXPORTS.u (a comment for UCM, read by the frontend). The package must have an EXPORTS.u. Imports are transitive; the same package is placed once; a cycle is an error that names it.
- **Own exports**: a BUILD.u sees the EXPORTS.u of its own package without importing it.
- **One typecheck**: the file that UCM compiles is assembled in order: the `use` lines of all parts (once, at the top), then the imported EXPORTS.u files (dependencies first), the package's own EXPORTS.u, and the BUILD.u. Types are checked by UCM in one pass: passing a `Target Q` where a `Target P` is expected is the same kind of error as inside one BUILD.u. A package without imports or exports is compiled unchanged.
- **Errors**: a compile error carries the note `the file that UCM compiled is assembled from: lines a-b: path ...`, so a line number can be mapped to the file it comes from.
- **Cache**: the compile cache key is the assembled file, so a change to an imported EXPORTS.u recompiles every package that imports it (directly or not), and nothing else.
- **Dependencies**: `Target.new` derives the dependency on a target from the use of its output as an input, whichever package built the value, so `//app:shout` depends on `//lib:greeter` by using its file.

## What this does not do

- A rule in a package that **does not import** cannot name another package's values. The label-to-definition mapping is the explicit exports, not an automatic one from `//lib:greeter`.
- Types of the rule libraries installed with `[libs]` are shared by every package already (one codebase, one hash); defining a Provider type in an EXPORTS.u gives the same for types of the repository. Independent rule libraries with look-alike types remain the open question of the spec.
- No hiding: everything in an EXPORTS.u is visible to importers.
- A change to an imported EXPORTS.u during a build is not detected as a change of a definition file (only BUILD.u and `DISCOVER.json` are).
