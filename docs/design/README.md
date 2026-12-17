# design

Holds the methods (how) for realizing the spec (what): API shapes, type / field structure, execution forms, backend candidates, implementation options, and so on.

## Operating rules

- The spec writes only what. When a means of realization is needed, write it in design.
- Dependencies are one-way, from design to spec. There are no links from spec to design (exception: only a pointer on the spec side saying "see design for the implementation").
- `design/` has the same area directory structure as `spec/`, and each document states at its beginning the corresponding spec and the requirements it satisfies.
- Design is discussed and examined after the spec is finalized. Until then, provisional descriptions are allowed.
- The `--spec-id` of bd points to a spec. A design is not a basis for a spec.
