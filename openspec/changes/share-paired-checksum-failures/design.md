# Design

## Context

AssessmentHTTP already caches successful responses. The optional archive collector repeats 404s across baseline and candidate, charging another request and 4 KiB each. Both phases remain incomplete anyway.

## Decisions

Use one small in-memory missing-checksum table owned by collect_phases. Key by the full configured URL; accept only a newly recorded, matching GET HTTP 404 failure from the HTTP client. Retain that original failure receipt on each affected row without renewing its timestamp. The existing 32-claim cap per phase bounds the table to 64 URLs. Separate calls get separate tables.

Do not cache verdicts or other failures. A successful sidecar is still compared with each phase's own artifact identity. Network, throttle, budget, deadline and malformed-response failures retain their existing behavior. A missing or mismatched failure receipt cannot populate the table.

## Risks / Trade-offs

A sidecar could appear after the first 404. Reuse lasts only for this collection and can only preserve an incomplete result; a later collection retries. Raw receipts and their timestamps remain bound in local evidence.

## Migration Plan

Demonstrate failing regressions, implement the scoped table, replay the retained inputs within the actual remaining allowance, then run normal local and hosted gates. Original packets and approvals are not modified or renewed.
