# Design

## Context

See proposal.md. AssessmentHTTP already enforces caller-specific transport/aggregate bounds; AssessmentCompilerLibraries already declares the 4-KiB checksum cap. The older optional archive-reference caller still uses the default 8-MiB allowance.

## Decisions

Reuse that constant at the call site. Keep checksum interpretation, advisory-first ordering, the 32-claim cap and missing-evidence states unchanged. A larger global budget would conceal the incorrect reservation rather than fix it.

## Risks / Trade-offs

An oversized checksum response now refuses at transport → retain explicit incomplete evidence. Missing checksums still remain unresolved; this change neither fetches artifact alternatives for this caller nor establishes complete provenance.

## Migration Plan

Add failing budget regressions, apply the transport parameter, replay recorded claims and run the normal local/hosted gates.
