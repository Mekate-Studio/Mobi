# Design

## Context

See proposal.md. Existing official tag capture retains object and peeled identities; the historical naming model already binds two independent publication correspondences, repository, baseline and interpreter. Unknown variant names currently remain blockers even when their numeric namespace and advertised target agree with recognized historical versions.

## Goals / Non-Goals

Add a historical-namespace naming inference with a second identity witness. Do not equate tags with canonical commits, infer omitted patches/ordinals, reinterpret arbitrary codenames, waive conflicting published records or relax assessment readiness.

## Decisions

- Parse only bounded numeric-root variants under supported build/v/IDE-era prefixes. Compare major/minor namespaces strictly below baseline; omitted patches/ordinals never enter version comparison or canonical identity.
- Build witness groups once from recognized canonical/build-version names, keyed by peeled target when present and object identity otherwise. Require every witness namespace to agree, with full member hashes and bounded examples. No object fetch or commit claim is needed.
- Require the existing Kotlin publication naming model and binding checks. An unresolved publication vetoes its entire advertised target, including aliases with other clean-looking witnesses. Cross-repository, missing, insufficient and changed evidence refuse.
- Keep inferred aliases out of canonical version groups and candidate releases. Add a separate historical counter and compact digest-bound summary while preserving the original partition equation and provider bounds.

## Risks / Trade-offs

- A coincident target mistaken for a release identity → numeric namespace corroboration, old-namespace guard and explicit naming-only authority.
- Dense aliases cause repeated hashing or giant reports → precompute witness groups once and retain bounded examples plus full membership hashes.
- Broad grammar hides future or contradictory names → refusal controls and no inference for current/newer namespaces, unsupported prefixes or unresolved publications.

## Migration Plan

Pass positive/refusal, annotation, accounting, binding and scale contracts; replay the retained advertisement with hash checks; freeze implementation for a fresh full automated run and verify its packet/cleanup before result-note edits. Pass all suites/static/OpenSpec, normal native hook and hosted CI in one implementation PR. Revert that PR for rollback. Leave merge/adoption/retirement to the maintainer.
