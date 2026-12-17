# Notes on compile cache and JIT

Corresponding spec: [compile cache](../../spec/caching/compile-cache.md)

In Unison 2.0.2 at the time of investigation, the LLVM JIT is experimental and off by default, and in normal mode it compiles after 100 calls. There is also no disk cache, so the benefit for short-lived queries may be small. The claim of 5 to 10 times the speed of the interpreter for typical code is not a measured value for a build workload.

Affine ability handlers are JIT targets, but non-affine continuations, `IO`, `Code` / `Value`, etc. fall back to the interpreter. For this reason, the Build / graph handler tries a simple design first, and the effect of the JIT is measured rather than assumed.
