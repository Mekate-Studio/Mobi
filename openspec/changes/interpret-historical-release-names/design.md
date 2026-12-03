# Design

## Context

See proposal.md. Full official advertisements and release pages are already retained in the shared bounded evidence ledger. Kotlin's historical build and shortened milestone formats now appear as unknown names; the app baseline remains Kotlin/exporter 2.5.0-RC.

## Goals / Non-Goals

Classify supported historical numeric namespaces with traceable evidence. Preserve current/newer identity uncertainty and all actual-code, security and qualification gates. No manual candidate investigation, broad historical allowlist, publication-date inference or new external acquisition.

## Decisions

- Isolate a pure Kotlin naming interpreter. Activate the three-component `build-` family only with at least two distinct older numeric cores in official published tag/title correspondences. Bind IDs, URLs, record digests, the exact baseline plus numeric core and interpreter hash. This is a naming inference, not proof of canonical artifact identity.
- Require valid official publication identity/time for inferred historical release records. Short two-component milestone names require an older major/minor namespace and exact normalized tag/title agreement; case and the documented supported separators may differ, but missing ordinals are not invented. Exact record-scoped aliases stay bounded by four release pages.
- Compare inferred historical names by numeric major/minor/patch core strictly below baseline. Same-core prereleases remain blocked even if the existing version comparator would order them before RC; neither version-family inference nor equal source names establish current selected identity.
- Preserve inconsistent repeated publication records and tag/title core conflicts as unresolved. Bind the interpreter to repository/baseline so naming evidence cannot transfer across components or baselines.
- Count same/newer inferred build leads as a blocked group tied to the complete raw advertisement digest. Never add them to eligible release rows or borrow another tag's notes/date/commit. This keeps review output compact while explicitly retaining unassessed membership. Unknown families remain gaps.
- Keep existing canonical release, Maven and candidate qualification behavior. No added provider requests, page budget increases, workflow expansion or new schedules.

## Risks / Trade-offs

- Naming corroboration is weaker than immutable publication/artifact correspondence → only strictly older cores receive classification; current/newer leads remain blocked and no retirement follows.
- Unrecognized names and inconsistent historical metadata remain → expose counts/evidence and preserve incomplete status, rather than silently waive them.
- Official metadata changes between runs → fresh evidence, existing packet binding/freshness checks and conservative duplicate-conflict handling apply.

## Migration Plan

Pass focused contracts and bounded retained-metadata replay, then run one fresh full automated local assessment, verify it before result-note edits, and complete normal native hook and hosted gates in one implementation PR. Revert the PR to remove the interpreter. Human merge and adoption decisions stay separate.
