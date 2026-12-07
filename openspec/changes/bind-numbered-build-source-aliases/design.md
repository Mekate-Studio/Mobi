## Context

Kotlin's retained advertisement contains numbered stable, Beta and RC build
tags. Fourteen share an advertised target with an exact canonical publication
whose version matches the tag before its build number. Many remaining tags
have similar names or a shared target alone. The acquired publication pages
and peeled-or-direct tag identity supply the two independent checks.

## Goals / Non-Goals

- Account for source correspondence with a distinct partition and full membership hash.
- Preserve independent commit validation and existing candidate and security gates.
- Leave artifact equivalence and unsupported naming conventions outside this proof.

## Decisions

- Accept only `build-<version>[-release]-<number>`, where version is a full
  stable, Beta or RC spelling. The exact spelling apart from case must match a
  strict canonical publication with matching title, date, notes and identity.
- Reuse canonical tag binding to detect version alias conflicts or overflow.
  Require the same peeled-or-direct target, and veto unresolved publication
  targets or competing canonical versions at that target.
- Keep this join out of canonical release lists and source intervals. Retain
  counts, precise scope and digests, with at most four examples. Complete pages
  are required to use evidence, so a truncated list cannot hide contradictions.

## Risks / Trade-offs

Squarely leave newer or additional build dialects unresolved. The join describes
an advertised object, and the canonical release still needs the existing commit
verification to establish an interval endpoint.

## Migration Plan

Run focused catalog contracts and a digest-checked replay, then the existing
full automated assessment and normal validation gates. Revert the implementation
PR to remove the additional evidence group.
