# Notes on compile cache and JIT

Corresponding spec: [compile cache](../../spec/caching/compile-cache.md)

In Unison 2.0.2 at the time of investigation, the LLVM JIT is experimental and off by default, and in normal mode it compiles after 100 calls. There is also no disk cache, so the benefit for short-lived queries may be small. The claim of 5 to 10 times the speed of the interpreter for typical code is not a measured value for a build workload.

Affine ability handlers are JIT targets, but non-affine continuations, `IO`, `Code` / `Value`, etc. fall back to the interpreter. For this reason, the Build / graph handler tries a simple design first, and the effect of the JIT is measured rather than assumed.

## Measured cold start and what was done (cantor-9ts)

[The spike](../../development/spikes/cold-start.md): a BUILD.u costs about 1.1 s to compile cold (typecheck and process start), a warm load is below 1 s for 30 packages. Done: the BUILD.u files that are not cached are compiled together (`cantor.frontend.precompile`, `CANTOR_COMPILE_JOBS`, default 4; about 2x faster cold on 8 cores), and the unit tests are not part of the library fingerprint. The cache key stays the content of the BUILD.u plus the fingerprint, not the hash of the definition closure (the closure is known only after the typecheck); the reasons and the alternatives that were not taken (module-level compile, a daemon) are in the spike.
