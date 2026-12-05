# Design

## Context

See proposal.md. The retained automated interval identifies a single unsupported root .space/CODEOWNERS change. Existing source formats already acquire full endpoint text through Git, verify modes/blobs/digests, and enforce byte/line/entry bounds. Space documentation describes ordered pattern/owner rules and last-match precedence.

## Goals / Non-Goals

Understand the structural purpose of upstream review policy without mistaking it for delivered behavior or selected dependency ownership. Do not evaluate globs, resolve users/teams, assess actual review approvals, contact owners or implement other platforms' CODEOWNERS dialects.

## Decisions

- Recognize only the exact root .space/CODEOWNERS path. Reuse complete endpoint acquisition, regular-file/blob checks and the shared source budgets; patch-only interpretation can hide unchanged or duplicate rules.
- Parse a bounded subset: ASCII unquoted path/glob tokens, bare owner identifiers and double-quoted literal owner names, with comments and external whitespace ignored. Retain owner quotation, rule/owner order and duplicates. Reject escapes, unfamiliar pattern constructs, sections, missing owners and malformed tokens explicitly. Structural comparison does not claim effective pattern matching or verified owner identity.
- Limit patterns to 1,024 bytes, owners to 256 bytes each and 64 per rule, with the existing 2,000-entry/256-KiB endpoint/4,096-byte-line limits and a 1-MiB normalized-record cap per endpoint. Existing aggregate interpreted-source and transport bounds remain.
- Emit added/removed occurrence counts and full normalized ordered declarations. Use a distinct upstream_review_configuration kind and upstream_review_metadata_changed finding. Reviewer tokens never enter Mobi symbol matching, and metadata alone requests no native qualification. The existing overall candidate qualifier remains unchanged for the dependency's actual code changes.

## Risks / Trade-offs

- More complex dialect constructs → explicit incomplete state; no generic GitHub/GitLab fallback.
- Structural/order change need not alter effective reviewers → report declarations and unevaluated pattern matching, not an effective-owner claim.
- Review labels resemble artifact/API owners → keep empty API symbols and explicit false provenance/retirement credit.

## Migration Plan

Pass focused contracts and transport/impact controls, freeze source for one full Kotlin-focused automated assessment and verify packet/freshness/cleanup before result-note edits. Pass all pinned suites, static/OpenSpec validation, the unchanged native commit hook and required CI in one implementation PR. Revert that PR for rollback. Human merge, adoption, exceptions and retirement stay separate.
