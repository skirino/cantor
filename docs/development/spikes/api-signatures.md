# Spike: stability of normalised API signatures (cantor-0j2i)

Question: can the identities that [public API compatibility](../../design/distribution/public-api-compatibility.md) records from the UCM codebase API be compared across releases?

Reproduce with `tools/spike/api_signatures.py` (`stability`, and `cost <codebase>`). UCM release/2.0.2, macOS arm64.

## Method

`ucm headless` serves `GET /<token>/api/projects/<project>/branches/<branch>/getDefinition?names=…` (and `/list?namespace=…`); it exits when its standard input ends, and holds the codebase lock while it runs. A signature comes as tokens in which every referenced type carries its full hash and type variables are marked. The normalisation drops layout, replaces references by their hashes and numbers the variables by first occurrence.

`stability` builds two codebases from nothing with the same definitions, the second with other names for the namespace, abilities, types and type variables (chosen so that the alphabetical order of the abilities flips) and with each ability list written in the other order.

## Results

| Point | Result |
|---|---|
| Order of abilities in a signature | Canonical: two functions that differ only in the written order print the same tokens, also with an ability variable among them and after renaming the abilities. Sorting them is not needed |
| Same definitions, other names, another codebase | The normalised tokens are equal for all five functions tried |
| `structural` against `unique[guid]` types | Both have the same hash in both codebases |
| `unique` types without a GUID | Equal too **in these codebases**, which is not a guarantee: a transcript derives the identity from the source file. The same declaration after one more declaration in the file got another hash. Only an explicit GUID keeps the identity across edits |
| Cost for the whole of `lib.base` | 9338 term names and 216 type names: walking 46 s, `getDefinition` 1027 s in batches of 100 (8842 distinct terms, no failures), load average about 5 to 10. About 17 minutes per release |
| Effect of a UCM upgrade on the tokens | **Not checked**: only release/2.0.2 is installed. The design already regenerates the old baseline with the new UCM |

## Consequences

- The design's normalisation is sufficient; no extra sorting.
- The report is a release-time step of tens of minutes for `lib.base`, not something for every CI run. It can be cached per namespace hash.
- A check on identities must compare with a recorded value; comparing two builds of the same sources does not show that an identity is pinned.
