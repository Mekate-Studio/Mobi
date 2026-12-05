# Design

## Context

See proposal.md. The retained automated endpoints each contain one unchanged ownerless pattern. Space documentation describes one or more owners; it does not establish empty-list behavior. Existing parsing already has complete verified endpoints, ordered occurrence-aware comparison and bounded output.

## Goals / Non-Goals

Retain observable declaration tokens and distinguish structural completeness from policy validity. Do not evaluate patterns, validate Space acceptance, resolve identities, infer exclusions/clearing or change runtime/provenance qualification.

## Decisions

- Represent a pattern with no owner tokens as the existing record shape with owners: []. Do not discard it or attach an exclusion action. It remains in order and in occurrence-aware deltas.
- Add interpretation: structural_declarations_only, policy_validity: not_established and effective_routing: not_evaluated to every successful policy analysis and metadata finding. Report ownerless record counts per endpoint and ownerless_semantics: not_interpreted when present.
- Structural completeness means every token was retained under the bounded reader. It is not a Space syntax-validity verdict; the existing state name stays compatible with other structural source formats. Unknown token syntax still refuses completely. This replaces the nonempty-list subset restriction, without weakening malformed owner or endpoint controls.
- Retain exact-path recognition and all existing input/output caps. Metadata alone still adds no native requirements; actual dependency qualification, security and human decisions remain independent.

## Risks / Trade-offs

- Empty records misread as supported exclusions → explicit unevaluated semantics, no exclusion action, no effective-owner claims, contracts on results and findings.
- New acceptance hides malformed names → empty quoted/escaped/invalid tokens continue to fail; add controls distinguishing token absence from malformed tokens.
- A later consumer equates complete with policy validity → expose independent scope/validity fields and document the distinction prominently.

## Migration Plan

Pass focused contracts and a hash-bound retained-input replay. Freeze source for one fresh full Kotlin-focused automated assessment using validated history, verify packet and cleanup before result-note edits, then run all suites/static/OpenSpec checks and the normal full native hook. Open one implementation PR and wait for required CI; merge stays human. Revert the PR for rollback. Preserve earlier dated refusals and approvals unchanged.
