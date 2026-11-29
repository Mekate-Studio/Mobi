# Design

## Context

See proposal.md. AssessmentCompilerLibraries has deterministic 32-publication selection and no continuation. AssessmentHTTP supplies per-run receipts and caching under a 128-request default. The normal local assessment already has a lease, 45-minute deadline, retained phase evidence and separate adoption decisions.

## Goals / Non-Goals

Advance supported publications with durable accounting and independently rederived evidence. Scoped recovery does not reconstruct or renew the full assessment packet, native qualification, advisories or approval; those still require end-to-end verification.

## Decisions

- Keep standalone HTTP defaults and the single-batch library API compatible. The normal assessment opts into 384 requests/256 MiB aggregate responses and a queue with eight batches, 32 publications/32 MiB per batch, 256 publication requests, 128 MiB cumulative bodies and a ten-minute wall deadline that never resets on resume. The original 45-minute outer deadline remains.
- Queue bindings include current source/Git/policy, exact qualification result, phase specifications and selected registry. Use an ignored atomic checkpoint beside provider bodies, with a nonblocking owned lease. Reserve request/body costs before transport so interruption cannot reset spent work. Successful requests replace reservations with actual body sizes; unknown failures keep conservative allowances.
- Cache only exact GET bodies with original receipt hashes and retrieval times. Reparse bodies through the same publication interpreter on resume. Validate all retained evidence before any new request; stored success/coverage flags have no authority. Queue time expiry is stricter than the policy's provider freshness.
- Apply a 4-KiB transport limit to checksums. Missing/invalid sidecars can lead to an 8-MiB artifact request at the same URL root; throttling, request exhaustion and deadlines pause work instead. No endpoint fallback or hash weakening.
- Drain batches automatically after both advisory phases and shared records. When publication work remains pending, defer optional archive leads so they cannot consume the queue's remaining whole-assessment budget. Recovery is publication-only and cannot claim refreshed advisory bindings.
- Provide `resume-release-publications QUEUE_JSON` for an ignored owned queue, rechecking current source/policy and writing a separate scoped result. It never edits the original assessment packet or restarts native builds.

## Risks / Trade-offs

Larger explicit request ceiling → bounded category/aggregate quotas and visible cost receipts. Missing sidecars → bounded artifact alternative. Interrupted in-flight request → retain the worst-case reservation. Expired/throttled/unsupported work → explicit paused/blocked state, no renewed deadline or automatic retry loop. Raw bodies → ignored storage under the existing evidence boundary.

## Migration Plan

Add transport/reference contracts, durable queue and integration/recovery contracts; demonstrate paired progress beyond the first batch with interruption/resume, then run full normal gates. No workflow or schedule changes. Reverting restores prior bounded incomplete behavior.
