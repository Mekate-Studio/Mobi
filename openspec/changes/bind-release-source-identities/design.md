# Design

## Context

See proposal.md. Catalog pages and complete official advertisements already share a bounded evidence ledger. Commit resolution currently happens later by an unqualified reference name. The adopted app tuple and all native jobs remain fixed.

## Goals / Non-Goals

Prove which advertised source is compared, while distinguishing advertised object identity from verified commit identity. Do not equate tags with published artifacts, assign inferred builds canonical authority, waive unrelated gaps or manually investigate candidates.

## Decisions

- Reuse the full advertisement and retain a compact binding for the baseline and canonical release rows. Keep original tag-object and peeled-object IDs separate: peeling need not produce a commit. An independent commit response must match before comparison. Treating every advertised SHA as a commit would overstate the evidence.
- Require the exact publication tag; bounded case/version aliases can corroborate source identity but cannot replace that tag or borrow publication notes/date. Conflicting aliases block rather than selecting whichever appears first. Retain at most 16 aliases per binding, with full membership count/digest on overflow.
- Retain official publication record hashes/IDs and reject inconsistent duplicate publication identities. Do not silently deduplicate conflicting metadata or select one baseline record by iteration order.
- Resolve explicit tag references through the existing commit endpoint, avoiding branch/tag name ambiguity. Bind repository, exact baseline/candidate tags, deriver and common inventory digest before requests; reject mismatches before compare/fallback.
- Check both API comparison endpoints against the verified commits. The existing bounded Git fallback can recover comparison defects using immutable commits; it cannot recover an identity mismatch by substituting another tag. Carry identity evidence through fallback.
- Add no acquisition, schedule, dependency, infrastructure or workflow YAML. Existing packet/source/freshness bindings protect retained evidence. Snapshot agreement does not promise that an upstream mutable tag will never move later.

## Risks / Trade-offs

- Legitimate aliases or duplicate metadata can conflict → report incomplete, preserve digests and require fresh automated evidence; no silent preference or manual waiver.
- Annotated tags can refer to non-commit objects → advertise only until independent commit resolution agrees.
- Provider data may move between collection and resolution → refuse the interval on disagreement; do not retry into a different identity.
- Existing catalog/impact/security gaps remain → preserve all required-stage blockers and the manual-assessment gate.

## Migration Plan

Run focused behavioral contracts and a no-request retained-metadata replay. Run one fresh full automated local assessment, verify it before result-note edits, then pass all pinned suites, static validation, the normal full native commit hook and required hosted checks in one implementation PR. Revert that PR for rollback. Human review/merge and adoption remain separate.
