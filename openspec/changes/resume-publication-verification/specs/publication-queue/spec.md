# Spec Delta

## Purpose

Allow paired publication verification to advance through bounded work while preserving evidence identity, freshness and explicit incomplete outcomes.

## ADDED Requirements

### Requirement: Batches advance pending publications
The assessment SHALL advance beyond completed publications automatically, deduplicate both phases and preserve remaining work at a bound. Per-batch and cumulative request, byte, publication and time costs SHALL be explicit and survive interruption.

#### Scenario: More than one batch
- **WHEN** the supported queue exceeds one batch and cumulative resources remain
- **THEN** subsequent batches assess pending publications without refetching valid completed evidence

### Requirement: Resume validates exact context and raw evidence
Resume SHALL require exact source, Git, policy, qualification, phase and registry identities. It SHALL rederive publication results from hash-verified raw bodies and original fresh receipts, rejecting symlinks, mutation, future/stale timestamps and expired queue deadlines.

#### Scenario: Evidence changed
- **WHEN** a retained body or binding differs or expires
- **THEN** resume refuses evidence credit and performs no new provider request

### Requirement: Same-registry artifact bytes can supply missing checksums
The collector SHALL support independent bounded artifact-byte verification when the configured registry lacks a usable SHA-256 sidecar. It SHALL preserve provider throttling and use no alternate registry or weaker digest.

#### Scenario: Missing sidecar
- **WHEN** a sidecar is unavailable and artifact retrieval fits remaining bounds
- **THEN** the collector compares independently retrieved artifact bytes with the captured input identity

### Requirement: Recovery preserves assessment authority
Publication recovery SHALL emit scoped evidence with original retrieval times and explicit incomplete states. It SHALL NOT renew a full assessment, advisory coverage, approval, adoption or retirement. Normal assessment SHALL retain advisory-first ordering and source/resource safeguards.

#### Scenario: Interrupted assessment
- **WHEN** publication work resumes from an interrupted queue
- **THEN** completed evidence is preserved without rerunning native jobs or changing the original assessment packet
