# Public Unison API compatibility

## Purpose and scope

This defines how managed Unison API changes are identified and evaluated when a repository selects another cantor-build release. It concerns the typed public declaration surface used by build sources and independent rule libraries. It is separate from exact source-dependency locking in [managed dependencies](../build-sources/managed-dependencies.md), runtime and wire compatibility in [runtime compatibility](runtime-compatibility.md), implementation identity, and long-term Action cache identity.

## Shared vocabulary and coexisting versions

The aim is that a repository can combine a cantor-build release with rule libraries built against other releases, and several versions of those libraries with one another, without first aligning their versions. Functions of different versions can coexist, so what has to agree is the types and abilities through which values pass between the engine, rule libraries, and build sources.

- **Shared vocabulary**: the types and abilities of cantor's rule API that rules and build sources use to declare targets and Actions and to read the source.
- **Interface definitions**: the types, such as Providers, through which rule libraries of one language or ecosystem pass values to one another and to build sources.

Requirements on the shared vocabulary:

- **Stable identity.** Each of its types and abilities has the same identity in every build of cantor-build and in every release. Building a release again does not create a new type.
- **Extension without a new identity.** Items of a declaration and operations of plan construction can be added later without changing the identity of an existing type or ability. The basic items are typed; only later additions use the means of extension.
- **Addition only.** The meaning of an existing item or operation does not change. A rule written against an older release keeps working with a newer one.
- **No silent ignoring.** A release that does not understand an item or operation that a rule or build source uses fails and says so. It does not drop it.
- **No types of other libraries** whose identity their releases can change. Otherwise a new release of such a library would split the vocabulary.
- **Checked before release.** A change of the identity of an existing type or ability fails the release check.

Interface definitions are separated from the rules that implement them, and are not changed once published. More information is added as a new type together with a conversion, not by editing an existing one.

These requirements keep types in agreement. They do not make Artifacts compatible: see [obtaining rule libraries](../build-sources/rule-libraries.md#packages-of-language-rules). A change that cannot meet them is an [incompatible transition](#fixed-releases-versus-upgrades).

## Generated public API identity

For each managed dependency, its full public Unison namespace or a mechanically generated public-namespace projection is inspected automatically from the release's definitions. Every declaration added to that public namespace enters the comparison without editing an API inventory or report generator. A curated list can record a smaller stability commitment, but cannot exclude declarations from the generated full-surface comparison. Correctness therefore cannot depend on a hand-maintained inventory that omits, for example, newly added Base declarations.

Generation and checking cover at least:

- for each exposed source-declared data type, its public name and the hash of that type declaration;
- for each other exposed declaration kind, including abilities, the corresponding declaration identity; and
- for each exposed function or value, its public name and the hash of its declared type, including referenced declaration identities and ability requirements.

A language built-in type has no source declaration hash to enumerate as if it were a managed data declaration. Where a public signature refers to one, its canonical built-in reference identity is retained instead. Built-ins are not given invented declaration hashes, and the separately required frontend / runtime identity checks still apply.

A function's implementation term hash is not its API signature hash. Changing its body while retaining its name, declared type, and all referenced type declarations need not be reported as an API signature change, although it necessarily changes the managed closure identity and can change behavior. Conversely, a renamed declaration or a change to a referenced public type declaration is not made compatible merely because source spelling or structural shape looks similar.

An API comparison between selected releases identifies per-name additions, removals, and changes to these declaration or type hashes. It is generated mechanically from the complete public namespace projection defined above and does not silently inspect only a small supported list while claiming that the entire managed library was checked. Inspecting the full public Base or JSON surface for changes does not, by itself, promise compatibility for every name in those libraries.

Loading a code bundle still checks the expected type before evaluation under [UCM](../build-sources/ucm.md#loading-rule-code-code-bundle). Independent `Target<P>` and Provider types still follow [runtime compatibility](runtime-compatibility.md#provider-type-compatibility): equal names or shapes and unrelated API reports cannot substitute for type identity or a deliberate adapter.

## Fixed releases versus upgrades

At a fixed selected release and fixed user dependency pins, the locked definition roots and public API hashes reproduce exactly under [exact-closure reproducibility](../build-sources/managed-dependencies.md#repository-selected-release-and-locked-closure). No compatibility negotiation is used to reinterpret those roots.

Selecting a different release is a different guarantee. The generated API check is performed whenever managed dependency compatibility is evaluated or an upgrade is proposed as compatible. A declaration/signature difference cannot be dismissed because the implementation has the same name or because an arbitrary old consumer still works. It is either handled compatibly within the supported contract or treated as an incompatible transition.

An incompatible transition must have an explicit version boundary and, for existing consumers intended to keep working, an explicit adapter, a preserved compatible API, or another deliberate coexistence mechanism. An adapter exposes the intended old/new type identities and performs any necessary conversion; renaming a new definition to an old public name does not retrofit type compatibility. Independent dependency releases are never automatically unified on the basis of names.

Old-consumer testing distinguishes source compatibility from cross-version value exchange. For a source-compatibility commitment within managed rule libraries and types, unchanged consumer source written for the old environment is compiled and evaluated against the new selected managed roots, and its supported behavior is checked. Merely compiling old-with-old and new-with-new tests does not establish that guarantee. The test does not imply that an already compiled code bundle is a drop-in binary artifact across frontend, runtime, or format changes.

Where independently compiled old and new consumers must exchange typed values, their endpoints are compiled against their actual respective roots, and the stipulated adapter or version boundary is exercised in that exchange. Testing each endpoint only within its own release does not establish cross-version compatibility. The public hash report and old-consumer tests complement each other: the former detects declaration changes across the generated surface, while the latter checks supported source use, behavior, and explicit value-exchange boundaries that a hash cannot establish.

No blanket compatibility promise is made for arbitrary `BUILD.u` source using every managed Base API after a managed-base upgrade. A direct use outside cantor-build's declared stability surface can require source changes or a separately pinned user-declared version. The names covered by any stronger stability commitment must be identified by the corresponding managed API and its compatibility policy, not implied by the presence of a complete generated change report.

## Not runtime, wire, or native compatibility

Public API declaration and signature hashes do not establish any of the following:

- that function behavior is unchanged when its implementation changes;
- that serialized values, code bundles, or object references can cross different runtime or codec versions;
- that a broker/client or native subprocess protocol remains compatible;
- that different platform-native artifacts can be substituted; or
- that Action results or plan-side caches remain valid across a change whose semantics enter their cache identity.

Those compatibility requirements are checked and versioned separately under [runtime compatibility](runtime-compatibility.md), [definition loading](definition-loading.md), [broker protocol](broker-protocol.md), and the managed release's native identity. An API-compatible release does not weaken those checks or implicit version handshakes. Conversely, a changed native/runtime implementation can retain exactly the same public Unison API while still requiring new artifacts or incompatible execution-protocol versions.

## Open questions

- The concrete declaration enumerator, construction of a mechanically enumerable public namespace, hash report format, and release tooling are design subjects.
- The [shared vocabulary](#shared-vocabulary-and-coexisting-versions) and published interface definitions carry the commitment above. Which managed rule functions carry an explicit stability commitment, and which old consumers establish it for each release, must be recorded with the release's compatibility policy. Public Base and JSON availability alone does not settle that question.
