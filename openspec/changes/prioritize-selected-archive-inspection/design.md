# Design

## Context

See proposal.md. The scanner currently walks downloaded scopes in cache-first order. Compiler classpaths and plugin fingerprints are captured afterward. In the retained pair, 2,146/2,145 downloaded JARs exhaust the 768-slot cap before any of the 153 matched selected library JARs in home scope are inspected.

## Goals / Non-Goals

Improve inspection coverage under the existing cap. Do not equate priority with verified ownership, increase provider or inspection allowances, inspect arbitrary source/SDK paths, infer directory ownership, or claim complete classpaths.

## Decisions

- Capture existing owner inputs once before scanning. Retain a priority manifest bound to compiler-classpath and selected-plugin capture digests. Only fingerprinted file JARs in owned cache/home scopes become hints; source/SDK inputs retain their independent roles.
- Bound hints to the existing 1,024 compiler inputs plus 512 plugin inputs, with 32-MiB manifest input. Match normalized paths and exact SHA-256/size against downloaded inventory before granting priority. Consistent duplicates collapse; conflicts, malformed records and unsafe paths refuse. Missing inventory entries remain unmatched with an explicit gap.
- Sort matched scope/path pairs before deterministic incidental pairs. Retain the 768-archive limit and explicit priority/total deferred counts. Unavailable capture falls back to bounded incidental inspection with an explicit incomplete-priority state, not selected coverage credit.
- Keep rehashing actual archives before reading metadata and keep metadata authority unchanged. Selection receipts describe coverage only; existing owner derivation, publisher-byte binding, advisory collection and native qualification continue independently.
- Retain the manifest and its digest-bound receipt through existing ignored evidence/bundling. Do not commit raw inventories or add a new schedule/workflow.

## Risks / Trade-offs

- Fewer incidental cache JARs inspected → retain total/deferred counts and archive-count gap; no complete runtime inventory claim.
- Selection hints mistaken for ownership → explicit non-authoritative scope and unchanged metadata/provenance flags plus contracts.
- Capture is incomplete or contradictory → explicit fallback state for unavailable capture, refusal for inconsistent identities, no manufactured priority credit.

## Migration Plan

Pass focused scanner/harness contracts and a retained-inventory ordering replay. Freeze source for one fresh full Kotlin-focused automated assessment using validated history. Verify packet and cleanup before result-note edits; retain compact coverage/cost and remaining gaps. Pass all suites/static/OpenSpec, the normal full native hook and hosted CI in one implementation PR. Leave merge/adoption to the maintainer; revert the PR for rollback.
