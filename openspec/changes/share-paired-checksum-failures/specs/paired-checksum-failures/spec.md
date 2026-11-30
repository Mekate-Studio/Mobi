## Purpose

Avoid repeating missing archive checksum requests within one assessment collection while retaining exact failure evidence and phase attribution.

## ADDED Requirements

### Requirement: Missing checksum evidence is shared within one collection

The collector SHALL reuse only an actual matching HTTP 404 GET receipt for the same configured checksum URL within a single collection. Affected rows SHALL remain incomplete and retain the original failure receipt and timestamp. Existing request, byte and per-phase claim limits SHALL remain unchanged.

#### Scenario: Both phases need the same absent sidecar

- **WHEN** baseline records a checksum 404 and candidate requests that URL
- **THEN** no second provider request is made and both rows retain the same original failure evidence without claiming verified bytes

#### Scenario: A failure has no matching transport receipt

- **WHEN** a checksum lookup raises 404 without a newly recorded matching GET failure
- **THEN** the lookup remains incomplete and cannot populate shared missing-checksum evidence

### Requirement: Other outcomes preserve independent interpretation

The collector SHALL preserve advisory-first ordering, independent successful checksum comparisons and existing handling of non-404 failures. Missing checksum evidence SHALL NOT establish complete provenance or an introduced or resolved finding.

#### Scenario: The candidate has a different artifact identity

- **WHEN** phases share a successful checksum URL but their artifact hashes differ
- **THEN** each phase compares the returned checksum to its own hash

#### Scenario: A lookup fails transiently

- **WHEN** baseline encounters a network, throttle, deadline or budget failure
- **THEN** that failure is not stored in the missing-checksum table

### Requirement: Missing evidence expires with the collection

The table SHALL be local to one collection and bounded by its existing claim limits. A later collection SHALL retry missing URLs and SHALL NOT inherit or renew a prior missing-checksum receipt.

#### Scenario: A sidecar appears before a later collection

- **WHEN** a new collection requests a URL that previously returned 404
- **THEN** it performs a new lookup and interprets the current response
