# Protobuf source-impact stage — December 1, 2026

The retained full assessment classified a compiler metadata schema as an
unsupported source format. This stage obtains exact endpoints through the
existing Git transport and compares a bounded proto2/proto3 subset, including
nested declarations, ordinary/oneof fields, presence, tags, types, enum values,
options and declaration order. It executes no compiler or generated code.

## Recorded interval result

The automated acquisition collected all 731 changed files from the original
immutable commit pair on November 30 at 19:41:05–19:41:43 UTC, taking 38.870
seconds. Its temporary Git store was removed. It retained complete schema text
with the original blob identities and SHA-256 values, under the existing
120-second deadline, 512-MiB store, 2,000-file and 16-MiB source-text bounds.

Final interpretation reused that bound acquisition after the complete required
endpoint set, content identities and Git transport identity were verified. It
needed no additional download. It ran December 1 at 21:02:59 UTC in 0.262 seconds,
with zero new provider requests and zero native workers.

The proto3 schema is now structurally decoded on both endpoints:

| Record kind | Baseline | Candidate |
| --- | ---: | ---: |
| Messages | 9 | 9 |
| Enums / enum values | 1 / 2 | 2 / 6 |
| Fields | 38 | 42 |
| Oneof groups | 2 | 2 |

There are eight removed and 17 added structural records, including order and
membership; these are not counts of removed public APIs. No generated Java/
Kotlin ownership match is credited: schema identifiers are not generated type
identities. Changed schemas retain `protobuf_generated_owner_unproven` and the
four native qualification obligations. Service ownership, other unsupported
formats and opaque binaries still keep impact incomplete. Wider selected-graph
provenance and catalog coverage remain separate automation work.

Original provider evidence is now stale: the original verifier reports
`provider_evidence_stale`. This historical parser replay renews no release,
advisory, native, adoption or retirement evidence. A fresh full assessment from
merged main remains necessary; manual new-release assessment stays gated.

## Bindings and validation

- Main: `a9d91dd64990fa6e07db4e4a08040386e1a182d7` (PR #146).
- Original packet: `4bd378aed4c7fcbaa299fc6050ea2155ed0aa22edc45ba4f4fb4d48b8d0fb302`.
- Original interval: `c85f6ae34a69de0501d4a62f39e1462c28932e60d2f696c4ed02939e66176359`.
- Acquired interval file: `5591d27e75ab90636d1b892b3b398ad115faf74d6ef45089104adaa0e25b9522`.
- Acquisition receipt: `e8f7182d5307eb16214ff642f0413ab07492c853dfab63ff8904bd244d893959`.
- Interpretation source: `c596584e56ea74238ede098028fcac6b5cacfe330a0afa969cc68ca80361aa7e`.
- Interpretation index: `a0c144714f52278eab9d3648ec9abc991b4a059110202a2892fd8a7f5419276c`.
- Interpretation proof: `aedd40a75c663e8046ff01f57a87889630cbdc3fe7a3089233a5661271e21dc3`.
- Proof file: `a1a6d57879b171147a23850ea93037f38dfb0bc37f63d8b95bb4df98cb971fd6`.

Proof, source/index, original report/interval, acquisition and impact digests
were verified before updating this record. Raw endpoint text, inventories and
logs stay ignored; originals were not modified. Schema/transport/impact and
oneof regressions failed before implementation. All 24 source-format contracts,
42 assessment contracts and 29 pinned suites pass, covering malformed syntax,
endpoint integrity, labels/tags/membership, depth/name/record/output limits and
service-path precedence and conservative ownership. Static and strict OpenSpec checks pass. Normal full
native and hosted receipts are recorded on the implementation PR.

The supported grammar, official references and limits are documented in the
[assessment playbook](../release-assessment.md). No policy ceiling, dependency
selection, risk exception, signing/delivery or workaround disposition changed.
