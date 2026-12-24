# Source Artifacts and the source snapshot

## Purpose and scope

This spec defines how source files of the repository (hand-written sources, settings files, lockfiles, and so on) become Artifacts and inputs to Actions, and the consistency of sources during a build.

## Turning sources into Artifacts

- A source file becomes an Artifact only if it is **declared as used in the build definition (`BUILD.u` and so on)**. Only when the build definition declares a file does the content of that file become an Artifact (an input with a content digest).
- A file that is not declared is not included in the input Artifacts of an Action. The whole host working tree is not made an implicit input ([input isolation](../hermeticity/input-isolation.md)); its [sparse virtual repository tree](../execution/action-semantics.md#canonical-repository-relative-paths) shows a declared source at its repository-relative path, without undeclared siblings or per-Action remapping.
- Files read by plan construction (target instantiation, discovery, dynamic graph expansion), such as build definitions, config, and lockfiles, are also read from the same source snapshot. These are treated as inputs to plan construction, separately from the Artifacts that become Action inputs through declaration.

## Paths that can be declared

- Only **files inside the build's one source repository** can be declared. An absolute path or a path that leaves the [repository boundary](../planning/query-resolution.md#repository-root-and-labels) (such as one that goes outside with `../`) is an error. A source is not resolved relative to a rule library's Share checkout or an external repository.
- A file in the directory of another package can also be declared as long as it is inside the repository. Initially, no restriction on file references by package boundary is imposed (the same policy as [restrictions on dependencies](../model/target.md#restricting-dependencies-visibility)).
- Multiple targets may declare the same file. The inputs of an Action are read-only ([protection of inputs](../execution/action-semantics.md#input-protection-and-writable-locations)), so they do not conflict.
- If a declared file is a symlink, the content of its destination is used. A symlink inside a directory is kept as it is (the link target string) (only a relative path that does not leave that directory). For details, see the [design](../../design/execution/action-spec.md).
- A **symlink pointing outside the repository** is an error (whether it is a file being read, a directory being enumerated, or inside an input directory). This is because the content of its destination is not part of the repository snapshot. A symlink pointing inside the repository may be followed.

## Glob and directory enumeration

Glob is allowed in the form of **enumerating a directory and declaring the files found**. No dedicated glob mechanism is provided.

- Enumeration is performed as an operation of the `Build` ability ([typed rule](../language-rules/typed-unison-rules.md)). The result of enumeration is recorded in the [read set](../planning/target-discovery.md), and adding a new file invalidates the instantiation cache.
- The result of enumeration is **returned sorted in UTF-8 byte order**. The order is the same across platforms (macOS, Linux), regardless of the order returned by the file system.
- Names excluded from the enumeration result are names that start with `.` and `cantor-out`. `.gitignore` is not interpreted. Any other exclusion is done by `BUILD.u` itself, by reading the content of files (including `.gitignore`).

## Source snapshot

**The content of source / config observed by a single build must be consistent.** That is, the content of all files read by a single build (build definitions, config, lockfiles, sources that become Artifacts) must be equivalent to that of the source tree at a single point in time. Even if a source is edited during the build, content from before and after the edit must not be mixed within the same build.

- This consistency also applies to the source / config snapshot that is the input of the discovery cache and the instantiation cache. The files read by discovery are recorded as the [read set](../planning/target-discovery.md) and used for the reuse decision of the cache.
- Obtaining the snapshot must not require a scan of the whole repository. It must be compatible with reading lazily only the files needed for the dependency closure of the requested targets ([lazy evaluation](../planning/lazy-evaluation.md)).
- Consistency is maintained by **detecting edits**. The build records, from start to end, what it observed of the source tree: the files and directories made inputs of Actions, the build definitions, the settings files, and the [read set](../planning/target-discovery.md#files-discovery-reads-and-the-read-set) of plan construction (files read, directories enumerated, and paths found not to exist), including what was checked to reuse a cached result, and what [graph validation](../planning/graph-validation.md) observed (such as whether an output path collides with an existing file or directory, and where nested packages begin). If anything differs from the recorded content at the end, that build fails and indicates that the user should "build again". A result in which content from before and after an edit is mixed is not returned as a success. A copy of the content at the start is not made (because a scan and copy of the whole repository is not required).

## Open questions

- An extension in which an edit during a build is not detected and failed on, but is not reflected in the current build (the content at the start is used). It will be considered when it becomes necessary.
