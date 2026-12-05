# Design

## Context

See proposal.md. The retained request for docs/topics/native-swift-export.md returns an empty list. Current authority acquisition stops there. Existing HTTP transport already bounds official hosts, bytes, requests, time and credentials and retains raw provider receipts.

## Goals / Non-Goals

Acquire dated official guide evidence without a current-page fallback or manual release investigation. Preserve unsupported lineage and applicability as explicit gaps. Do not infer semantic equivalence, release inclusion of issue fixes, adoption or workaround retirement.

## Decisions

- Select repository revisions at the two official release timestamps, validate their commit/tree/date fields, and require a supported ancestry relation. Resolve one native-swift-export.md under the official English docs/topics tree at each revision. Complete recursive trees, safe unique paths, regular-file modes and matching content/blob identities are required; do not guess a new path or trust download URLs.
- Request ancestry metadata on comparison page two, where GitHub omits first-page changed-file patches, while retaining the 512-KiB cap. Distinguish curl's size-limit exit 63 from a network failure. The first live attempt's original error and interrupted qualification remain immutable evidence; recovery must complete before rerunning corrected source.
- Pin path history to the candidate revision and walk back to a graph-proven baseline ancestor. Date filters alone can omit backdated commits. Bound traversal to 16 records, retain each supported modified-file snapshot, verify candidate/baseline boundary contents, and refuse changed paths, additions/removals/renames, merges, ambiguous relations and truncated commit-file lists. This is the official API's pinned path-history model, not an unrestricted repository graph crawler.
- Bound trees to the shared 8-MiB response cap and 100,000 records, guide bodies to 256 KiB each and 2 MiB total, and commit detail responses to 512 KiB. All requests remain in the existing shared assessment budget/deadline/cache with no retry, fallback, new schedule or credential forwarding.
- Report acquisition separately from applicability. Any intervening guide changes, including change-and-revert histories, retain authority_document_applicability_unproven until an automated actual-code interpreter can assess them. Keep sample/issue collection and authority roles separate. Preserve partial evidence without complete-history credit.

## Risks / Trade-offs

- Repository/source API layout changes → explicit missing/ambiguous/truncated states; no latest-content substitution.
- Supported path history can encounter complex moves or merges → retain a specific lineage gap instead of claiming coverage.
- More official source requests consume the same budget → publication-byte work can remain deferred; record actual cost rather than expanding bounds.

## Migration Plan

Pass contracts and documentation checks, then freeze source for one Kotlin-focused full automated assessment. Verify packet integrity/freshness and cleanup before result-note edits. Pass the normal native commit hook and required CI in one implementation PR, leaving merge and critical decisions to the maintainer. Revert that PR for rollback.
