## Context

The Kotlin assessment prepares a common version across the compiler, native
utilities and exporter. GitHub release pages, a tag advertisement and the
exporter's Maven metadata currently feed the catalog.

## Goals / Non-Goals

- Surface versions listed by any of the three exact Maven coordinates.
- Require all three exact listings before treating a Kotlin release as a
  coordinated qualification candidate.
- Explain residual build leads with complete provider accounting. Keep their
  source binding, notes and release dates as separate requirements.

## Decisions

- Reuse the coordinated dependency list from patch preparation and the existing
  bounded metadata parser and registry setting. Preserve exact Maven spelling,
  since the selected version becomes part of the artifact URL.
- Record each expected coordinate and its listing outcome. A missing, malformed
  or capped response cannot support an absence claim. Keep successful sibling
  coordinate evidence when one acquisition fails.
- Join existing unbound build names to exact official GitHub release tag spellings
  and exact Maven version strings. Report bounded counts, membership digests and
  examples. An absence applies only to the named captured sources.
- Keep the raw tag partition and canonical release/source identity logic. A
  listing does not prove a build tag's commit, date, notes or artifact bytes.

## Risks / Trade-offs

Additional metadata requests share the existing request and byte budgets.
A version listed by only one coordinate can surface an incomplete outcome even
when currently unavailable for coordinated qualification.

## Migration Plan

Verify focused contracts and the retained provider subset, then run one fresh
automated assessment and the normal validation gates. Revert the implementation
PR for rollback.
